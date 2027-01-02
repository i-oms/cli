#!/usr/bin/env bash
# ============================================================================
#  SSH MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Hosts in ~/.ssh/config, key pairs, the agent, known hosts and tunnels.
#  Sheets 01 hosts  02 keys  03 agent  04 known hosts  05 tunnels
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–5  a sheet
#         Enter  connect · view key · agent add/remove · tunnel start/stop
#         i new (host / key / known host / tunnel)  e edit  d remove
#         C duplicate host  n rename  v view (ssh -G)  y copy to clipboard
#         Space mark  a mark all  t tags  T test  R test all   (hosts)
#         X run a command  F facts (system, load, disk)  f copy files
#         K copy a key to the host  V audit: risky settings
#         P passphrase  x fix permissions  S sign (certificate)  R replace
#         the key on every host that uses it   (keys)
#         a start agent / add all  c clear  A autostart  (agent)
#         A start a tunnel at login or boot  H hash known_hosts
#         / find (tag:web)  r refresh  ? help  s settings
#         q quit (toolbox: q/b back, Q quit all)
#  Mouse  click row = select · click again = Enter · wheel = scroll
#         click a sheet tab = switch
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [HOST | KEY]…  risky settings, key and certificate problems
#         -h / --help   this text
#  Env    SSH_TOOL_DIR (default ~/.ssh), SSH_TOOL_TUNNELS (saved tunnels),
#         SSH_TOOL_FACTS (cached facts), SSH_CERT_WARN=14 (days)
#  Edits  keep every other line, back up to <file>.bak-<time>, pass ssh -G
#  Config settings.conf, tunnels.conf and facts.conf next to this script
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "SSH Manager needs bash."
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

# Shared TUI runtime, resolved from this script (never $PWD). A lone copy of
# this folder still prints its tables with --list; only the TUI needs it.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
# Key type names and the weak-key rule (lib/sshkeys.sh, shared with the users
# tool). Only the TUI uses them; --list works without it.
SK_LIB="${SCRIPT_DIR}/../../lib/sshkeys.sh"
# shellcheck source=../../lib/sshkeys.sh
[[ -r $SK_LIB ]] && . "$SK_LIB"
# ut_clip, the clipboard helper (lib/util.sh, shared with the net tool).
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
# fl_* (the tags of hosts.conf), dt_* (days left of a certificate), ck_* (--check).
# --list works without them.
for _l in fleet dates check; do
	# shellcheck source=/dev/null
	[[ -r ${SCRIPT_DIR}/../../lib/$_l.sh ]] && . "${SCRIPT_DIR}/../../lib/$_l.sh"
done

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- Where things live ----------------------------------------------------------
# ssh itself reads ~/.ssh of the account (the passwd home, not $HOME, in Git
# Bash). SSH_TOOL_DIR points the tool somewhere else (tests, a second
# account's files); then every ssh call gets -F and the known_hosts path.
SSH_DIR=${SSH_TOOL_DIR:-${HOME:-~}/.ssh}
SSH_CFG="$SSH_DIR/config"
KNOWN_FILE="$SSH_DIR/known_hosts"
TUN_FILE=${SSH_TOOL_TUNNELS:-${SCRIPT_DIR}/tunnels.conf}
FACTS_FILE=${SSH_TOOL_FACTS:-${SCRIPT_DIR}/facts.conf} # the last answers of F, with their time
TUN_DIR="${TMPDIR:-/tmp}/cli-toolbox-ssh-${UID:-0}" # control sockets + pids
SSH_F=()
[[ -n ${SSH_TOOL_DIR:-} ]] && SSH_F=(-F "$SSH_CFG" -o "UserKnownHostsFile=$KNOWN_FILE")
SEP=$'\x1e' # list separator inside one |-field (forwards, options)

# --- State ------------------------------------------------------------------
SHEETS=5 # 0 hosts  1 keys  2 agent  3 known  4 tunnels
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
TUI_NAME="SSH Manager"
SUBTITLE="hosts, keys, agent, known hosts, tunnels"
SHEET_FULL=(HOSTS KEYS AGENT KNOWN TUNNELS)
SHEET_ABBR=(HOST KEY AGT KNWN TUN)
SHEET_COUNTED=(1 1 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="connect"
MARKS=" " # hosts only
MARK_ACT="X run a command"
NMARK=0
F_MK=()

SSHOK=pending # pending | ok | missing
LOADED=0
JOB="" # scan | test | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0 0)

SSH_VER=""   # OpenSSH_10.3p1
CFG_ERR=""   # first error line of `ssh -G` on the config ("" = fine)
AGENT=""     # on | none (no agent reachable) | empty (running, no keys)
WIN_AGENT="" # Windows OpenSSH agent service: running | stopped | absent | ""
DIR_PERM=""  # drwx------
CFG_PERM=""

H_ALIAS=() H_FILE=() H_LINE=() H_END=() H_HN=() H_USER=() H_PORT=() H_ID=()
H_JUMP=() H_FWD=() H_FA=() H_OPTS=() H_WILD=() H_KIND=() H_IDOK=() H_TAGS=()
K_NAME=() K_PRIV=() K_PUB=() K_TYPE=() K_BITS=() K_FP=() K_CMT=() K_PASS=()
K_PERM=() K_DATE=() K_STATE=() K_USED=() K_LOADED=() K_EPOCH=()
A_BITS=() A_FP=() A_CMT=() A_TYPE=()
G_NAME=() G_KEY=() G_FP=() G_TYPE=() G_ON=() # agent sheet rows
N_LINE=() N_MARK=() N_HOSTS=() N_TYPE=() N_FLAG=() N_TAIL=()
T_NAME=() T_KIND=() T_SPEC=() T_HOST=() T_ALIVE=() T_PID=() T_SRC=() T_SINCE=() T_BOOT=()
# Certificates (X-cert.pub), one per row of KEYS with the state "cert".
C_NAME=() C_KIND=() C_ID=() C_SERIAL=() C_FROM=() C_TO=() C_DAYS=() C_ST=() C_WHO=() C_CA=() C_OPT=()
FT_N=() FT_T=() # hosts.conf: names and tags (the fleet tool writes it)
# Facts of a host (F): alias, when, system, kernel, uptime s, load, CPUs, memory
# total / available KB, disk / total KB and percent used.
FX_A=() FX_T=() FX_OS=() FX_KRN=() FX_UP=() FX_LOAD=() FX_CPU=() FX_MT=() FX_MA=() FX_DT=() FX_DP=()
# Findings: level (crit | warn | note), name (host or key), index on HOSTS or -1, text.
AU_L=() AU_N=() AU_H=() AU_T=()
NOW=0 # when the last scan ran
# derive's cross references for the detail pane: key indexes per host, hosts
# that jump through a host, and known_hosts line counts by state and key type.
H_KEYS=() H_VIA=() H_FTAGS=() H_FACT=()
K_ALL=()  # every host whose settings name the key, through patterns too
K_MAY=()  # hosts that name no key at all: they try the default key files
K_CERT=() # index of its certificate, "" = none
NK_OK=0 NK_HASH=0 NK_DUP=0 NK_BAD=0 NK_CA=0 NK_ED=0 NK_RSA=0 NK_EC=0 NK_OTHER=0
# Reachability results survive rescans (keyed by alias).
RC_A=() RC_S=() RC_M=()

# --- Small helpers (no lib: --list uses them) --------------------------------
on_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}
ssh_x() { ssh ${SSH_F[@]+"${SSH_F[@]}"} "$@"; }

# Every run on a host that nobody watches: it can ask nothing, refuses a host key
# that is unknown or changed, and takes no agent, X11 or forward of the config
# along. A ProxyJump hop is a second ssh that does not get these options, so an
# askpass that always fails keeps it from asking too.
Q_OPTS=(-o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=yes -o UpdateHostKeys=no
	-o LogLevel=ERROR -o ForwardAgent=no -o ForwardX11=no -o ClearAllForwardings=yes
	-o PermitLocalCommand=no -o ControlMaster=no)
q_opts() { # a RemoteCommand in the config would refuse ours; the option is newer than CentOS 7's ssh
	local v=${SSH_VER#OpenSSH_} m
	v=${v%%p*}
	m=${v#*.}
	[[ $v =~ ^[0-9]+\.[0-9]+ && ${#Q_OPTS[@]} -eq 20 ]] || return 0
	((10#${v%%.*} > 7 || (10#${v%%.*} == 7 && 10#${m%%.*} >= 6))) && Q_OPTS+=(-o RemoteCommand=none)
	return 0
}
ssh_q() { # [option…] host [command]
	SSH_ASKPASS=false SSH_ASKPASS_REQUIRE=force ssh_x "${Q_OPTS[@]}" -T "$@"
}

trim_to() { # var text : text without leading/trailing blanks
	local _t=$2
	_t=${_t#"${_t%%[![:space:]]*}"}
	_t=${_t%"${_t##*[![:space:]]}"}
	printf -v "$1" '%s' "$_t"
}

exp_home() { # path -> EP with ~ expanded
	EP=$1
	case $EP in "~") EP=$HOME ;; "~/"*) EP="$HOME/${EP#\~/}" ;; esac
}

hop_split() { # one ProxyJump hop -> HP_PRE ("user@", "ssh://") HP_HOST HP_POST (":22")
	HP_PRE="" HP_HOST=$1 HP_POST=""
	[[ $HP_HOST == [sS][sS][hH]://* ]] && HP_PRE=${HP_HOST:0:6} HP_HOST=${HP_HOST:6}
	if [[ $HP_HOST == *@* ]]; then
		HP_PRE+="${HP_HOST%@*}@"
		HP_HOST=${HP_HOST##*@}
	fi
	[[ $HP_HOST == \[* ]] && return 0 # an IPv6 address is no alias
	case $HP_HOST in
	*:*) HP_POST=":${HP_HOST#*:}" HP_HOST=${HP_HOST%%:*} ;;
	*/*) HP_POST="/${HP_HOST#*/}" HP_HOST=${HP_HOST%%/*} ;;
	esac
}

# --- Scan (background job; also --list) ---------------------------------------
# Output lines, |-separated (a | inside a value becomes ¦):
#   V|version|config error|agent|win agent|dir perm|config perm|now
#   H|alias|file|line|end|hostname|user|port|ids|jump|fwd|fwdagent|opts|wild|kind|tags
#   K|name|priv|pub|type|bits|fp|comment|pass|perm|date|state|epoch
#   C|name|kind|id|serial|from|to|days|state|principals|ca|options
#   F|name|tags                     (hosts.conf)
#   M|alias|time|os|kernel|up|load|cpus|mem|avail|disk|used%   (facts.conf)
#   A|bits|fp|comment|type
#   N|line|marker|hosts|type|flag|key tail
#   T|name|kind|spec|host|alive|pid|source|since|boot
B_ALIAS="" B_FILE="" B_LINE=0 B_END=0 B_HN="" B_USER="" B_PORT="" B_ID="" B_JUMP=""
B_FWD="" B_FA="" B_OPTS="" B_WILD=0 B_KIND="" B_N=0 B_TAGS=""
cfg_emit() {
	[[ -n $B_ALIAS ]] || return 0
	[[ $B_KIND == global && $B_N -eq 0 ]] && return 0
	local f
	for f in B_ALIAS B_HN B_USER B_ID B_JUMP B_FWD B_OPTS; do
		printf -v "$f" '%s' "${!f//|/¦}"
	done
	printf 'H|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$B_ALIAS" "$B_FILE" "$B_LINE" "$B_END" \
		"$B_HN" "$B_USER" "$B_PORT" "$B_ID" "$B_JUMP" "$B_FWD" "$B_FA" "$B_OPTS" "$B_WILD" "$B_KIND" "$B_TAGS"
}

cfg_new_block() { # alias kind line
	B_ALIAS=$1 B_KIND=$2 B_LINE=$3 B_END=$3 B_HN="" B_USER="" B_PORT="" B_ID="" B_JUMP=""
	B_FWD="" B_FA="" B_OPTS="" B_N=0 B_WILD=0 B_TAGS=""
	case $1 in *[\*\?\!]*) B_WILD=1 ;; esac
	[[ $2 == host ]] || B_WILD=1
}

parse_cfg() { # file depth : H lines for every block, Include files after it
	local f=$1 d=${2:-0} raw line key val n=0 nc=0 g tg=""
	local -a incs=()
	[[ -r $f ]] || return 0
	((d > 4)) && return 0
	shopt -q nocasematch || nc=1
	shopt -s nocasematch
	cfg_new_block "(top of ${f##*/})" global 1
	B_FILE=$f
	while IFS= read -r raw || [[ -n $raw ]]; do
		n=$((n + 1))
		line=${raw%$'\r'}
		trim_to line "$line"
		if [[ -z $line || $line == \#* ]]; then # tags: among the comments right above a Host
			if [[ -z $line ]]; then tg=""; elif sk_tags_line "$line"; then tg=$SK_TL; fi
			continue
		fi
		key=${line%%[[:space:]=]*}
		val=${line#"$key"}
		val=${val#"${val%%[![:space:]]*}"}
		val=${val#=}
		trim_to val "$val"
		case $key in
		host | match)
			cfg_emit
			if [[ $key == [hH]* ]]; then cfg_new_block "$val" host "$n"; else cfg_new_block "match $val" match "$n"; fi
			B_FILE=$f B_TAGS=$tg tg=""
			continue
			;;
		include) incs+=("$val") ;;
		hostname) [[ -z $B_HN ]] && B_HN=$val ;;
		user) [[ -z $B_USER ]] && B_USER=$val ;;
		port) [[ -z $B_PORT ]] && B_PORT=$val ;;
		identityfile) B_ID+="${B_ID:+ }${val//\"/}" ;;
		proxyjump) [[ -z $B_JUMP ]] && B_JUMP=$val ;;
		localforward) B_FWD+="L ${val}${SEP}" ;;
		remoteforward) B_FWD+="R ${val}${SEP}" ;;
		dynamicforward) B_FWD+="D ${val}${SEP}" ;;
		forwardagent) B_FA=$val ;;
		*) B_OPTS+="${key} ${val}${SEP}" ;;
		esac
		tg=""
		B_END=$n
		B_N=$((B_N + 1))
	done <"$f"
	cfg_emit
	((nc)) && shopt -u nocasematch
	for g in ${incs[@]+"${incs[@]}"}; do
		exp_home "$g"
		g=$EP
		[[ $g == /* || $g == [A-Za-z]:* ]] || g="$SSH_DIR/$g"
		# The pattern may be a glob (config.d/*): expanded on purpose here.
		for g in $g; do [[ -f $g ]] && parse_cfg "$g" $((d + 1)); done
	done
	return 0
}

key_pass() { # private key file -> KP: yes | no | ?
	local l1="" l2=""
	KP="?"
	{ IFS= read -r l1 && IFS= read -r l2; } <"$1" 2>/dev/null
	l1=${l1%$'\r'} l2=${l2%$'\r'}
	case $l1 in
	*"BEGIN ENCRYPTED PRIVATE KEY"*) KP=yes ;;
	*"BEGIN OPENSSH PRIVATE KEY"*)
		# "openssh-key-v1\0" + cipher "none" + kdf "none" = no passphrase.
		case $l2 in b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQ*) KP=no ;; *) KP=yes ;; esac
		;;
	*"PRIVATE KEY"*) if [[ $l2 == *ENCRYPTED* ]]; then KP=yes; else KP=no; fi ;;
	esac
}

scan_job() {
	prog_total 3
	local ver="" err="" agent=none wina="" dperm="" cperm="" line f n d rc now nowl
	if ! command -v ssh >/dev/null 2>&1; then
		printf 'E|missing\n'
		return 0
	fi
	# Every slow probe starts at once (each launch is 0.5–2 s on Windows) and
	# writes to its own file; the results are read after one wait.
	# Plain files with a unique prefix: no mkdir fork.
	d="${TMPDIR:-/tmp}/ssh-scan.$$.$RANDOM"
	[[ -z $SSH_VER ]] && { ssh -V >"$d.ver" 2>&1 & }
	[[ -r $SSH_CFG ]] && {
		ssh -G -F "$SSH_CFG" cli-toolbox-check >/dev/null 2>"$d.cfg"
		echo $? >"$d.cfg.rc"
	} &
	[[ -n ${SSH_AUTH_SOCK:-} ]] && {
		ssh-add -l >"$d.agent" 2>/dev/null
		echo $? >"$d.agent.rc"
	} &
	on_win && { MSYS_NO_PATHCONV=1 sc.exe query ssh-agent >"$d.win" 2>/dev/null & }
	[[ -d $SSH_DIR ]] && { (cd -- "$SSH_DIR" && ls -lna) >"$d.ls" 2>/dev/null & }
	# Key age: GNU and busybox stat, else the BSD one (which refuses -c at once).
	[[ -d $SSH_DIR ]] && { (cd -- "$SSH_DIR" && { stat -c '%Y %n' -- * || stat -f '%m %N' -- *; }) >"$d.stat" 2>/dev/null & }
	scan_boot "$d"

	# Key pairs: private keys by their first line, public keys by .pub.
	local -a kn=() kp=() kq=() ks=()
	local priv pub st first i=0
	prog_step
	for f in "$SSH_DIR"/*; do
		[[ -f $f ]] || continue
		n=${f##*/}
		case $n in
		config | config.* | known_hosts* | authorized_keys* | environment | rc | agent.env | *.bak* | *.old | *.log | *.tmp) continue ;;
		esac
		priv="" pub=""
		if [[ $n == *.pub ]]; then
			[[ -f ${f%.pub} ]] && continue # listed with its private twin
			pub=$f st=pubonly
			[[ $n == *-cert.pub ]] && st=cert
		else
			first=""
			IFS= read -r first <"$f" 2>/dev/null
			[[ $first == *"PRIVATE KEY"* ]] || continue
			priv=$f st=ok
			if [[ -f $f.pub ]]; then pub=$f.pub; else st=orphan; fi
		fi
		kn+=("$n") kp+=("$priv") kq+=("$pub") ks+=("$st")
	done
	# Fingerprints: one ssh-keygen over all public keys (one line each, in
	# order); keys without a .pub get their own call. If the counts disagree
	# (a broken .pub), every key gets its own call instead.
	local -a kf=()
	local np=0 pl
	: >"$d.pubs"
	for ((i = 0; i < ${#kn[@]}; i++)); do
		[[ -n ${kq[$i]} ]] || continue
		pl=""
		IFS= read -r pl <"${kq[$i]}" 2>/dev/null
		printf '%s\n' "${pl%$'\r'}" >>"$d.pubs"
		np=$((np + 1))
	done
	((np)) && { ssh-keygen -l -f "$d.pubs" >"$d.fps" 2>/dev/null & }
	for ((i = 0; i < ${#kn[@]}; i++)); do
		[[ -z ${kq[$i]} ]] && { ssh-keygen -l -f "${kp[$i]}" >"$d.key.$i" 2>/dev/null & }
		[[ ${ks[$i]} == cert ]] && { ssh-keygen -L -f "${kq[$i]}" >"$d.cert.$i" 2>/dev/null & }
	done
	wait
	if ((np)) && [[ -r $d.fps ]]; then
		while IFS= read -r pl; do kf+=("$pl"); done <"$d.fps"
		if ((${#kf[@]} == np)); then
			np=0
			for ((i = 0; i < ${#kn[@]}; i++)); do
				[[ -n ${kq[$i]} ]] || continue
				printf '%s\n' "${kf[$np]}" >"$d.key.$i"
				np=$((np + 1))
			done
		else
			for ((i = 0; i < ${#kn[@]}; i++)); do
				[[ -n ${kq[$i]} ]] && ssh-keygen -l -f "${kq[$i]}" >"$d.key.$i" 2>/dev/null
			done
		fi
	fi

	if [[ -r $d.ver ]]; then IFS= read -r ver <"$d.ver"; else ver=$SSH_VER; fi
	ver=${ver%%,*}
	if [[ -r $d.cfg.rc ]]; then
		read -r rc <"$d.cfg.rc"
		[[ $rc == 0 ]] || IFS= read -r err <"$d.cfg"
		err=${err%$'\r'}
	fi
	if [[ -r $d.agent.rc ]]; then
		read -r rc <"$d.agent.rc"
		case $rc in 0) agent=on ;; 1) agent=empty ;; *) agent=none ;; esac
		if [[ $rc == 0 ]]; then
			local bits rest fp cm ty
			while IFS= read -r line; do
				line=${line%$'\r'}
				[[ -n $line ]] || continue
				# 256 SHA256:abc comment words (ED25519)
				bits=${line%% *} rest=${line#* }
				fp=${rest%% *}
				rest=${rest#* }
				ty=${rest##*(}
				ty=${ty%)}
				cm=${rest% (*}
				printf 'A|%s|%s|%s|%s\n' "$bits" "$fp" "${cm//|/¦}" "$ty"
			done <"$d.agent"
		fi
	fi
	if [[ -r $d.win ]]; then
		line=$(<"$d.win")
		case $line in *RUNNING*) wina=running ;; *STOPPED*) wina=stopped ;; *) wina=absent ;; esac
	fi

	# Modes and dates of everything in ~/.ssh (bare names from the one ls).
	local -a pn=() pm=() pd=()
	if [[ -r $d.ls ]]; then
		local mode lk u g sz mo dy tm nm
		while read -r mode lk u g sz mo dy tm nm; do
			[[ -n $nm ]] || continue
			nm=${nm%$'\r'}
			nm=${nm%% -> *}
			pn+=("$nm") pm+=("$mode") pd+=("$mo $dy $tm")
		done <"$d.ls"
		for ((n = 0; n < ${#pn[@]}; n++)); do
			case ${pn[$n]} in
			.) dperm=${pm[$n]} ;;
			config) cperm=${pm[$n]} ;;
			esac
		done
	fi
	read -r now nowl <<<"$(date '+%s %Y-%m-%dT%H:%M:%S')"
	printf 'V|%s|%s|%s|%s|%s|%s|%s\n' "$ver" "${err//|/¦}" "$agent" "$wina" "$dperm" "$cperm" "$now"

	parse_cfg "$SSH_CFG" 0

	local -a en=() ee=()
	if [[ -r $d.stat ]]; then
		while read -r rc line; do [[ $rc =~ ^[0-9]+$ ]] && en+=("$line") ee+=("$rc"); done <"$d.stat"
	fi
	local kl ty bits fp cm pass j PM PD PE
	for ((i = 0; i < ${#kn[@]}; i++)); do
		ty="" bits="" fp="" cm="" pass="-" kl=""
		[[ -r $d.key.$i ]] && IFS= read -r kl <"$d.key.$i"
		kl=${kl%$'\r'}
		if [[ -n $kl ]]; then
			bits=${kl%% *}
			kl=${kl#* }
			fp=${kl%% *}
			kl=${kl#* }
			ty=${kl##*(}
			ty=${ty%)}
			cm=${kl% (*}
			[[ $cm == "no comment" ]] && cm=""
		fi
		if [[ -n ${kq[$i]} ]]; then
			IFS=' ' read -r line line cm <"${kq[$i]}" 2>/dev/null
			cm=${cm%$'\r'}
		fi
		if [[ -n ${kp[$i]} ]]; then
			key_pass "${kp[$i]}"
			pass=$KP
		fi
		PM="" PD=""
		for ((j = 0; j < ${#pn[@]}; j++)); do
			[[ ${pn[$j]} == "${kn[$i]}" ]] && PM=${pm[$j]} PD=${pd[$j]} && break
		done
		# The older of the two files: a new comment or passphrase rewrites one.
		PE=""
		for ((j = 0; j < ${#en[@]}; j++)); do
			[[ ${en[$j]} == "${kn[$i]}" || ${en[$j]} == "${kn[$i]}.pub" ]] || continue
			[[ -z $PE || ${ee[$j]} -lt $PE ]] && PE=${ee[$j]}
		done
		printf 'K|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${kn[$i]}" "${kp[$i]}" "${kq[$i]}" "$ty" "$bits" "$fp" \
			"${cm//|/¦}" "$pass" "$PM" "$PD" "${ks[$i]}" "$PE"
		[[ -r $d.cert.$i ]] && cert_scan "${kn[$i]}" "$now" "$nowl" <"$d.cert.$i"
	done

	# known_hosts: one row per line; same host + type with another key = changed.
	prog_step
	if [[ -r $KNOWN_FILE ]]; then
		local -a kh=() kt=() kk=()
		local mk hs kty key flag j
		n=0
		while IFS= read -r line || [[ -n $line ]]; do
			n=$((n + 1))
			line=${line%$'\r'}
			[[ -z $line || $line == \#* ]] && continue
			mk=""
			if [[ $line == @* ]]; then
				mk=${line%% *}
				line=${line#* }
			fi
			read -r hs kty key _ <<<"$line"
			flag=""
			[[ $mk == @revoked ]] && flag=revoked
			[[ $mk == @cert-authority ]] && flag=ca
			if [[ -z $flag ]]; then
				for ((j = 0; j < ${#kh[@]}; j++)); do
					[[ ${kh[$j]} == "$hs" && ${kt[$j]} == "$kty" ]] || continue
					if [[ ${kk[$j]} == "$key" ]]; then flag=dup; else flag=changed; fi
				done
			fi
			kh+=("$hs") kt+=("$kty") kk+=("$key")
			printf 'N|%s|%s|%s|%s|%s|%s\n' "$n" "$mk" "${hs//|/¦}" "$kty" "$flag" "${key: -10}"
		done <"$KNOWN_FILE"
	fi

	# Tunnels: saved ones (tunnels.conf) and the forwards in the config.
	local tn tk ts th pid since alive boot own=0
	tun_dir_ok && own=1
	if [[ -r $TUN_FILE ]]; then
		while IFS='|' read -r tn tk ts th; do
			tn=${tn%$'\r'} th=${th%$'\r'}
			[[ -z $tn || $tn == \#* ]] && continue
			pid="" since="" alive=dead
			((own)) && [[ -r $TUN_DIR/$tn.pid ]] && read -r pid since <"$TUN_DIR/$tn.pid"
			[[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null && alive=alive
			boot_state "$tn" "$d"
			[[ $BST == on ]] && alive=alive pid=$BPID since=""
			boot=""
			[[ -n $BST ]] && boot=1
			printf 'T|%s|%s|%s|%s|%s|%s|saved|%s|%s\n' "$tn" "$tk" "$ts" "$th" "$alive" "$pid" "$since" "$boot"
		done <"$TUN_FILE"
	fi
	rm -f -- "$d".* 2>/dev/null
	# The tags of hosts.conf (lib/fleet.sh) and the cached facts.
	if [[ -n ${_FLEET_LIB_LOADED:-} ]]; then
		fl_load "${TOOLBOX_HOSTS:-$SCRIPT_DIR/../../hosts.conf}"
		for ((i = 0; i < ${#FL_NAME[@]}; i++)); do printf 'F|%s|%s\n' "${FL_NAME[$i]}" "${FL_TAGS[$i]}"; done
	fi
	[[ -r $FACTS_FILE ]] && while IFS= read -r line; do
		[[ $line == M\|* ]] && printf '%s\n' "${line//[[:cntrl:]]/}"
	done <"$FACTS_FILE"
	prog_step
	return 0
}

# --- Applying the scan (fork-free) ----------------------------------------------
reach_of() { # alias -> RS / RM (stored test result)
	local i
	RS="" RM=""
	for ((i = 0; i < ${#RC_A[@]}; i++)); do
		[[ ${RC_A[$i]} == "$1" ]] && RS=${RC_S[$i]} RM=${RC_M[$i]} && return 0
	done
	return 1
}

reach_set() { # alias state message
	local i
	for ((i = 0; i < ${#RC_A[@]}; i++)); do
		if [[ ${RC_A[$i]} == "$1" ]]; then
			RC_S[i]=$2 RC_M[i]=$3
			return 0
		fi
	done
	RC_A+=("$1") RC_S+=("$2") RC_M+=("$3")
}

scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l m n o got=0
	H_ALIAS=() H_FILE=() H_LINE=() H_END=() H_HN=() H_USER=() H_PORT=() H_ID=()
	H_JUMP=() H_FWD=() H_FA=() H_OPTS=() H_WILD=() H_KIND=() H_IDOK=() H_TAGS=()
	K_NAME=() K_PRIV=() K_PUB=() K_TYPE=() K_BITS=() K_FP=() K_CMT=() K_PASS=()
	K_PERM=() K_DATE=() K_STATE=() K_USED=() K_LOADED=() K_EPOCH=()
	C_NAME=() C_KIND=() C_ID=() C_SERIAL=() C_FROM=() C_TO=() C_DAYS=() C_ST=() C_WHO=() C_CA=() C_OPT=()
	FT_N=() FT_T=()
	facts_reset
	A_BITS=() A_FP=() A_CMT=() A_TYPE=()
	N_LINE=() N_MARK=() N_HOSTS=() N_TYPE=() N_FLAG=() N_TAIL=()
	T_NAME=() T_KIND=() T_SPEC=() T_HOST=() T_ALIVE=() T_PID=() T_SRC=() T_SINCE=() T_BOOT=()
	SSHOK=ok
	while IFS='|' read -r tag a b c d e f g h i j k l m n o; do
		case $tag in
		E) SSHOK=missing got=1 ;;
		V)
			SSH_VER=$a CFG_ERR=$b AGENT=$c WIN_AGENT=$d DIR_PERM=$e CFG_PERM=$f NOW=${g:-0}
			q_opts
			got=1
			;;
		H)
			H_ALIAS+=("$a") H_FILE+=("$b") H_LINE+=("$c") H_END+=("$d") H_HN+=("$e")
			H_USER+=("$f") H_PORT+=("$g") H_ID+=("$h") H_JUMP+=("$i") H_FWD+=("$j")
			H_FA+=("$k") H_OPTS+=("$l") H_WILD+=("${m:-0}") H_KIND+=("$n") H_TAGS+=("$o")
			;;
		K)
			K_NAME+=("$a") K_PRIV+=("$b") K_PUB+=("$c") K_TYPE+=("$d") K_BITS+=("$e")
			K_FP+=("$f") K_CMT+=("$g") K_PASS+=("$h") K_PERM+=("$i") K_DATE+=("$j") K_STATE+=("$k") K_EPOCH+=("$l")
			;;
		C)
			C_NAME+=("$a") C_KIND+=("$b") C_ID+=("$c") C_SERIAL+=("$d") C_FROM+=("$e") C_TO+=("$f")
			C_DAYS+=("$g") C_ST+=("$h") C_WHO+=("$i") C_CA+=("$j") C_OPT+=("$k")
			;;
		F) FT_N+=("$a") FT_T+=("$b") ;;
		M) facts_add "$a" "$b" "$c" "$d" "$e" "$f" "$g" "$h" "$i" "$j" "$k" ;;
		A) A_BITS+=("$a") A_FP+=("$b") A_CMT+=("$c") A_TYPE+=("$d") ;;
		N) N_LINE+=("$a") N_MARK+=("$b") N_HOSTS+=("$c") N_TYPE+=("$d") N_FLAG+=("$e") N_TAIL+=("$f") ;;
		T)
			T_NAME+=("$a") T_KIND+=("$b") T_SPEC+=("$c") T_HOST+=("$d") T_ALIVE+=("$e")
			T_PID+=("$f") T_SRC+=("$g") T_SINCE+=("$h") T_BOOT+=("$i")
			;;
		esac
	done
	((got)) || return 1
	[[ $SSHOK == ok ]] || return 0
	derive
	return 0
}

derive() { # cross references: key ↔ hosts, key ↔ agent, config forwards → tunnels
	local i j id used ok any hop k
	H_KEYS=() H_VIA=()
	for ((j = 0; j < ${#H_ALIAS[@]}; j++)); do H_KEYS[j]="" H_VIA[j]=""; done
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		used="" any=0
		for ((j = 0; j < ${#H_ALIAS[@]}; j++)); do
			for id in ${H_ID[$j]}; do
				exp_home "$id"
				if [[ $EP == "${K_PRIV[$i]}" || $EP == "${K_PUB[$i]}" || $EP == "$SSH_DIR/${K_NAME[$i]}" ]]; then
					used+="${used:+ }${H_ALIAS[$j]%% *}"
					H_KEYS[j]+="${H_KEYS[j]:+ }$i"
				fi
			done
		done
		K_USED[i]=$used
		K_LOADED[i]=0
		for ((j = 0; j < ${#A_FP[@]}; j++)); do
			[[ -n ${K_FP[$i]} && ${A_FP[$j]} == "${K_FP[$i]}" ]] && K_LOADED[i]=1
		done
	done
	for ((j = 0; j < ${#H_ALIAS[@]}; j++)); do
		ok=1
		if [[ -n ${H_ID[$j]} ]]; then
			ok=0
			for id in ${H_ID[$j]}; do
				exp_home "$id"
				case $EP in *%* | *\$*) ok=1 ;; esac # tokens: cannot check
				[[ -f $EP ]] && ok=1
			done
		fi
		H_IDOK[j]=$ok
		# ProxyJump hops: each named host learns who jumps through it.
		for hop in ${H_JUMP[$j]//,/ }; do
			hop_split "$hop"
			hop=$HP_HOST
			for ((k = 0; k < ${#H_ALIAS[@]}; k++)); do
				((k != j)) && [[ " ${H_ALIAS[$k]} " == *" $hop "* ]] || continue
				[[ " ${H_VIA[k]} " == *" ${H_ALIAS[$j]%% *} "* ]] || H_VIA[k]+="${H_VIA[k]:+ }${H_ALIAS[$j]%% *}"
				break
			done
		done
	done
	NK_OK=0 NK_HASH=0 NK_DUP=0 NK_BAD=0 NK_CA=0 NK_ED=0 NK_RSA=0 NK_EC=0 NK_OTHER=0
	for ((i = 0; i < ${#N_LINE[@]}; i++)); do
		case ${N_FLAG[$i]} in
		changed | revoked) NK_BAD=$((NK_BAD + 1)) ;;
		dup) NK_DUP=$((NK_DUP + 1)) ;;
		ca) NK_CA=$((NK_CA + 1)) ;;
		*)
			case ${N_HOSTS[$i]} in
			"|1|"* | "¦1¦"*) NK_HASH=$((NK_HASH + 1)) ;;
			*) NK_OK=$((NK_OK + 1)) ;;
			esac
			;;
		esac
		case ${N_TYPE[$i]} in
		*ed25519*) NK_ED=$((NK_ED + 1)) ;;
		*rsa*) NK_RSA=$((NK_RSA + 1)) ;;
		*ecdsa*) NK_EC=$((NK_EC + 1)) ;;
		*) NK_OTHER=$((NK_OTHER + 1)) ;;
		esac
	done
	# Agent sheet: every key file, then identities the agent holds from elsewhere.
	G_NAME=() G_KEY=() G_FP=() G_TYPE=() G_ON=()
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		[[ -n ${K_PRIV[$i]} ]] || continue
		G_NAME+=("${K_NAME[$i]}") G_KEY+=("$i") G_FP+=("${K_FP[$i]}") G_TYPE+=("${K_TYPE[$i]}") G_ON+=("${K_LOADED[$i]}")
	done
	for ((j = 0; j < ${#A_FP[@]}; j++)); do
		any=0
		for ((i = 0; i < ${#K_FP[@]}; i++)); do [[ ${K_FP[$i]} == "${A_FP[$j]}" ]] && any=1; done
		((any)) && continue
		G_NAME+=("${A_CMT[$j]:-${A_FP[$j]:7:12}}") G_KEY+=(-1) G_FP+=("${A_FP[$j]}") G_TYPE+=("${A_TYPE[$j]}") G_ON+=(1)
	done
	# Config forwards become tunnels named cfg:<alias> (pid files use cfg_<alias>).
	local fw pid since alive tn
	for ((j = 0; j < ${#H_ALIAS[@]}; j++)); do
		[[ -n ${H_FWD[$j]} && ${H_WILD[$j]} == 0 ]] || continue
		tn="cfg:${H_ALIAS[$j]%% *}"
		fw=${H_FWD[$j]%"$SEP"}
		T_NAME+=("$tn") T_KIND+=(cfg) T_SPEC+=("${fw//$SEP/, }") T_HOST+=("${H_ALIAS[$j]%% *}")
		pid="" since="" alive=dead
		tun_pidfile "$tn"
		tun_dir_ok && [[ -r $TPF ]] && read -r pid since <"$TPF"
		[[ $pid =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null && alive=alive
		T_ALIVE+=("$alive") T_PID+=("$pid") T_SRC+=(config) T_SINCE+=("$since") T_BOOT+=("")
	done
	facts_map
	for ((j = 0; j < ${#H_ALIAS[@]}; j++)); do
		H_FTAGS[j]=""
		((H_WILD[j])) && continue
		for ((k = 0; k < ${#FT_N[@]}; k++)); do
			[[ " ${H_ALIAS[$j]} " == *" ${FT_N[$k]} "* ]] && H_FTAGS[j]=${FT_T[$k]}
		done
	done
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		K_CERT[i]=""
		for ((k = 0; k < ${#C_NAME[@]}; k++)); do
			[[ ${C_NAME[$k]} == "${K_NAME[$i]}" || ${C_NAME[$k]} == "${K_NAME[$i]%.pub}-cert.pub" ]] && K_CERT[i]=$k
		done
	done
	audit
}

# The folder is in a place where everybody may create files: one that is a link or
# belongs to somebody else is not read, and nothing is started or stopped through it.
tun_dir_ok() { [[ -d $TUN_DIR && ! -L $TUN_DIR && -O $TUN_DIR ]]; }

tun_dir_make() { # the folder, private and ours; 1 = refused (said)
	local m=""
	[[ -z $GATE ]] || return 0
	[[ -e $TUN_DIR || -L $TUN_DIR ]] || (umask 077 && mkdir -p -- "$TUN_DIR")
	if ! tun_dir_ok; then
		printf '  %s%s is a link or belongs to somebody else: no tunnel is started through it.%s\n' "$RE" "$TUN_DIR" "$R"
		return 1
	fi
	on_win && return 0 # no POSIX modes there; the temp folder is private
	read -r m _ <<<"$(ls -ldn -- "$TUN_DIR")"
	[[ ${m:4:6} == ------ ]] && return 0
	if [[ ${m:5:1} == w || ${m:8:1} == w ]]; then
		printf '  %sOthers can write to %s, so its contents cannot be trusted. Look at it, remove it and try again.%s\n' "$RE" "$TUN_DIR" "$R"
		return 1
	fi
	chmod 700 "$TUN_DIR"
}

tun_pidfile() { # name -> TPF (and TCS, its control socket)
	local safe=${1//:/_}
	TPF="$TUN_DIR/$safe.pid"
	TCS="$TUN_DIR/$safe.sock"
}

# --- Job control ----------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading ~/.ssh…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	prog_begin
	bg_start scan_job && return 0
	JOB=""
	scan_apply <<EOF
$(scan_job)
EOF
	prog_end
	LOADED=1
	build_list
}

# Reachability: a login with ssh_q (never a prompt, host keys strict and not written).
test_one() { # alias -> X|alias|state|message
	local out rc raw
	raw="${TMPDIR:-/tmp}/ssh-test.$$.$RANDOM"
	(umask 077 && : >"$raw")
	ut_tmo 15 ssh_q -- "$1" exit </dev/null >"$raw" 2>&1
	rc=$?
	out=$(tr -d '\000\r' <"$raw")
	rm -f -- "$raw"
	if ((rc == 0)); then
		WS=ok WM="connected and logged in (key auth)"
	elif ((rc == 124)); then
		WS=down WM="no answer within 15 s"
	else why_of "$rc" "$out"; fi
	printf 'X|%s|%s|%s\n' "$1" "$WS" "${WM//|/¦}"
}

test_job() { # alias... : tested in parallel
	local a i=0 d
	d="${TMPDIR:-/tmp}/ssh-tests.$$"
	mkdir -p "$d" || return 1
	for a in "$@"; do
		test_one "$a" >"$d/$i" &
		i=$((i + 1))
	done
	wait
	cat "$d"/* 2>/dev/null
	rm -rf -- "$d"
}

start_facts() { # alias...
	action_busy && return
	if [[ $JOB == scan || $JOB == test || $JOB == facts ]]; then
		toast "wait — ${BUSY_MSG}" "$YE"
		return
	fi
	BUSY_MSG="asking $# host(s)…"
	JOB=facts
	toast "" ""
	bg_start facts_job "$@" || {
		JOB=""
		toast "cannot start a background job" "$RE"
	}
}

start_test() { # alias...
	action_busy && return
	if [[ $JOB == scan || $JOB == test || $JOB == facts ]]; then
		toast "wait — ${BUSY_MSG}" "$YE"
		return
	fi
	if (($# == 1)); then BUSY_MSG="testing $1…"; else BUSY_MSG="testing $# hosts…"; fi
	JOB=test
	toast "" ""
	bg_start test_job "$@" || {
		JOB=""
		toast "cannot start a background job" "$RE"
	}
}

test_apply() { # BG_OUT of test_job
	local tag a s m n=0 ok=0 last=""
	while IFS='|' read -r tag a s m; do
		[[ $tag == X ]] || continue
		reach_set "$a" "$s" "$m"
		n=$((n + 1))
		[[ $s == ok ]] && ok=$((ok + 1))
		last="$a: $m"
	done <"$BG_OUT"
	if ((n == 1)); then
		if ((ok)); then toast "✔ $last" "$GR"; else toast "✖ $last" "$YE"; fi
	elif ((n > 1)); then
		if ((ok == n)); then toast "✔ $n hosts log in" "$GR"; else toast "$ok of $n hosts log in — see each row" "$YE"; fi
	fi
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	prog_end
	case $j in
	scan)
		LOADED=1
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			build_list
			toast "could not read ~/.ssh — press r to retry" "$RE"
		fi
		;;
	test)
		((rc == 0)) && test_apply
		build_list
		;;
	facts)
		facts_take <"$BG_OUT"
		if ((FN && FOK == FN)); then
			toast "✔ facts of $FOK host(s)" "$GR"
		else toast "$FOK of $FN hosts answered${FLAST:+ — $FLAST}" "$YE"; fi
		build_list
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

# --- Audit (fork-free, once per scan): settings and keys that deserve a look ----------
pat_match() { # alias patterns : as the Host line reads them, "!x" excludes
	local p hit=1
	local -a ps=()
	read -r -a ps <<<"$2"
	for p in ${ps[@]+"${ps[@]}"}; do
		# shellcheck disable=SC2053 # patterns on purpose
		if [[ $p == !* ]]; then [[ $1 == ${p#!} ]] && return 1; elif [[ $1 == $p ]]; then hit=0; fi
	done
	return "$hit"
}

opt_of() { # index option : its first value in that block -> OV
	local e rest=${H_OPTS[$1]}
	OV=""
	while [[ -n $rest ]]; do
		e=${rest%%"$SEP"*}
		rest=${rest#*"$SEP"}
		if [[ ${e%% *} == "$2" ]]; then
			OV=${e#* }
			OV=${OV//\"/}
			return 0
		fi
	done
	return 1
}

au_add() { # level name host-index text
	AU_L+=("$1") AU_N+=("$2") AU_H+=("$3") AU_T+=("$4")
}

audit() { # -> AU_*, K_ALL, K_MAY
	local i j k w a v nc=0 only ids lim=${SSH_KEY_HOSTS:-5} warn=${SSH_CERT_WARN:-14}
	local -a wb=() ms=()
	AU_L=() AU_N=() AU_H=() AU_T=()
	[[ $lim =~ ^[0-9]{1,6}$ ]] || lim=5
	[[ $warn =~ ^[0-9]{1,6}$ ]] || warn=14
	shopt -q nocasematch || nc=1
	shopt -s nocasematch
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do K_ALL[i]="" K_MAY[i]=""; done
	# Blocks for more than one host. Other Match blocks depend on things only ssh knows.
	for ((j = 0; j < ${#H_ALIAS[@]}; j++)); do
		((H_WILD[j])) && [[ ${H_KIND[$j]} != match || ${H_ALIAS[$j]} == "match all" ]] && wb+=("$j")
	done
	for ((j = 0; j < ${#H_ALIAS[@]}; j++)); do
		a=${H_ALIAS[$j]%% *}
		[[ ${H_KIND[$j]} == host ]] || a=${H_ALIAS[$j]}
		if opt_of "$j" stricthostkeychecking && [[ $OV == no || $OV == off ]]; then
			v=warn
			((H_WILD[j])) && v=crit
			au_add "$v" "$a" "$j" "StrictHostKeyChecking $OV: a server that pretends to be this one is not noticed. Remove the line, or use accept-new."
		fi
		opt_of "$j" userknownhostsfile && [[ $OV == /dev/null* ]] &&
			au_add warn "$a" "$j" "UserKnownHostsFile /dev/null: host keys are never remembered, so a changed one is not noticed."
		((H_WILD[j])) && [[ -n ${H_FA[$j]} && ${H_FA[$j]} != no ]] &&
			au_add warn "$a" "$j" "ForwardAgent ${H_FA[$j]} for every host it matches: root on any of them can log in with your keys. Set it only on a host you trust, or use ProxyJump."
		((H_WILD[j])) && continue
		ms=()
		for w in ${wb[@]+"${wb[@]}"}; do
			[[ ${H_KIND[$w]} != host ]] || pat_match "$a" "${H_ALIAS[$w]}" || continue
			ms+=("$w")
		done
		ids=${H_ID[$j]} only=""
		opt_of "$j" identitiesonly && only=$OV
		for k in ${H_KEYS[$j]:-}; do [[ " ${K_ALL[$k]} " == *" $a "* ]] || K_ALL[k]+="${K_ALL[k]:+ }$a"; done
		for w in ${ms[@]+"${ms[@]}"}; do
			ids+=${H_ID[$w]}
			[[ -z $only ]] && opt_of "$w" identitiesonly && only=$OV
			for k in ${H_KEYS[$w]:-}; do [[ " ${K_ALL[$k]} " == *" $a "* ]] || K_ALL[k]+="${K_ALL[k]:+ }$a"; done
		done
		if [[ -z $ids ]]; then
			for ((i = 0; i < ${#K_NAME[@]}; i++)); do
				case ${K_NAME[$i]} in id_rsa | id_ecdsa | id_ecdsa_sk | id_ed25519 | id_ed25519_sk) K_MAY[i]+="${K_MAY[i]:+ }$a" ;; esac
			done
		elif [[ $only != yes ]]; then
			au_add note "$a" "$j" "No IdentitiesOnly yes: every key of the agent is offered too, which shows them to the server and can end in \"too many authentication failures\"."
		fi
	done
	((nc)) && shopt -u nocasematch
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		k=0
		for w in ${K_ALL[$i]}; do k=$((k + 1)); done
		((lim && k >= lim)) && au_add note "${K_NAME[$i]}" -1 "One key for $k hosts: who gets it reaches all of them. R replaces it everywhere."
		[[ -n ${_SK_LIB_LOADED:-} ]] || continue # --list from a lone folder
		key_state "$i"
		case $KS in
		dsa) au_add warn "${K_NAME[$i]}" -1 "A DSA key: OpenSSH no longer accepts it." ;;
		perms) au_add warn "${K_NAME[$i]}" -1 "Others can read the private key, so ssh refuses it. x fixes the modes." ;;
		weak) au_add note "${K_NAME[$i]}" -1 "RSA with ${K_BITS[$i]} bits: make a new ed25519 key." ;;
		esac
	done
	for ((i = 0; i < ${#C_NAME[@]}; i++)); do
		case ${C_ST[$i]} in
		expired) au_add crit "${C_NAME[$i]}" -1 "The certificate expired on ${C_TO[$i]/T/ }: the server refuses it. S on the key signs again." ;;
		early) au_add warn "${C_NAME[$i]}" -1 "The certificate is not valid before ${C_FROM[$i]/T/ }." ;;
		*) [[ -n ${C_DAYS[$i]} ]] && ((C_DAYS[i] < warn)) && au_add warn "${C_NAME[$i]}" -1 "The certificate ends in ${C_DAYS[$i]} day(s), on ${C_TO[$i]/T/ }." ;;
		esac
	done
	return 0
}

audit_show() { # every finding, the worst first; the same one for many is said once
	local lv i j n=0 seen=$'\n' t
	printf 'Settings and keys that deserve a look (%s)\n' "$SSH_DIR"
	for lv in crit warn note; do
		for ((i = 0; i < ${#AU_L[@]}; i++)); do
			t=${AU_T[$i]//[[:cntrl:]]/?}
			[[ ${AU_L[$i]} == "$lv" && $seen != *$'\n'"$lv $t"$'\n'* ]] || continue
			seen+="$lv $t"$'\n'
			n=$((n + 1))
			printf '\n%-5s %s\n' "$lv" "$t"
			for ((j = i; j < ${#AU_L[@]}; j++)); do
				[[ ${AU_L[$j]} == "$lv" && ${AU_T[$j]//[[:cntrl:]]/?} == "$t" ]] || continue
				printf '      %s' "${AU_N[$j]//[[:cntrl:]]/?}"
				((AU_H[j] >= 0)) && printf '  (%s:%s)' "${H_FILE[${AU_H[$j]}]}" "${H_LINE[${AU_H[$j]}]}"
				printf '\n'
			done
		done
	done
	((n)) || printf '\nNothing found.\n'
	printf '\nNot looked at: Match blocks with conditions, /etc/ssh/ssh_config, and the servers themselves.\n'
	printf '"toolbox ssh --check" reports crit and warn; a note never fails a check.\n'
}

tool_check() { # --check [HOST | KEY]… : lib/check.sh holds the contract
	local i j hit
	if [[ -z ${_CHECK_LIB_LOADED:-} || -z ${_TUI_LIB_LOADED:-} || -z ${_SK_LIB_LOADED:-} ]]; then
		printf 'ssh: --check needs the lib folder of the toolbox\n' >&2
		return 3
	fi
	ck_begin ssh "$@" || return "$CK_RC"
	scan_apply <<EOF
$(scan_job)
EOF
	if [[ $SSHOK != ok ]]; then
		ck_add unknown - "ssh was not found on PATH"
		ck_end
		return
	fi
	if [[ -n $CFG_ERR ]]; then ck_add crit config "ssh cannot read the config: $CFG_ERR"; else ck_add ok config "ssh reads it"; fi
	if ((NK_BAD)); then ck_add warn known_hosts "$NK_BAD line(s) are revoked or disagree with another key of the same host"; else ck_add ok known_hosts "no changed keys"; fi
	for ((i = 0; i < ${#AU_L[@]}; i++)); do
		[[ ${AU_L[$i]} == note ]] || ck_add "${AU_L[$i]}" "${AU_N[$i]}" "${AU_T[$i]}"
	done
	# What has no problem is known too, so a name can be asked for.
	for ((j = 0; j < ${#H_ALIAS[@]}; j++)); do
		[[ ${H_KIND[$j]} == host ]] || continue
		hit=0
		for ((i = 0; i < ${#AU_L[@]}; i++)); do [[ ${AU_H[$i]} == "$j" && ${AU_L[$i]} != note ]] && hit=1; done
		((hit)) || ck_add ok "${H_ALIAS[$j]%% *}" "nothing risky"
	done
	for ((j = 0; j < ${#K_NAME[@]}; j++)); do
		hit=0
		for ((i = 0; i < ${#AU_L[@]}; i++)); do [[ ${AU_H[$i]} == -1 && ${AU_N[$i]} == "${K_NAME[$j]}" && ${AU_L[$i]} != note ]] && hit=1; done
		((hit)) || ck_add ok "${K_NAME[$j]}" "nothing wrong"
	done
	ck_end
}

# --- Lists ------------------------------------------------------------------
host_state() { # host index -> HS (word) / HC (code)
	local j=$1
	HS="untested" HC=d
	if [[ ${H_KIND[$j]} == global ]]; then
		HS=defaults
		return
	fi
	if ((H_WILD[j])); then
		HS=pattern
		return
	fi
	if ((! H_IDOK[j])); then
		HS="no key" HC=r
		return
	fi
	reach_of "${H_ALIAS[$j]%% *}" || return 0
	case $RS in
	ok) HS=ok HC=g ;;
	auth) HS="auth fail" HC=y ;;
	hostkey) HS="key ?" HC=y ;;
	changed) HS=changed HC=r ;;
	*) HS=down HC=r ;;
	esac
}

key_state() { # key index -> KS / KC (the most important problem wins)
	local i=$1
	KS=ok KC=g
	case ${K_STATE[$i]} in
	cert)
		KS=cert KC=d
		[[ -n ${K_CERT[$i]:-} ]] && cert_state "${K_CERT[$i]}"
		return
		;;
	pubonly)
		KS="pub only" KC=d
		return
		;;
	orphan)
		KS="no .pub" KC=y
		return
		;;
	esac
	if [[ ${K_TYPE[$i]} == DSA ]]; then
		KS=dsa KC=r
		return
	fi
	if ! on_win && [[ -n ${K_PERM[$i]} && ${K_PERM[$i]:4:6} != "------" ]]; then
		KS=perms KC=r
		return
	fi
	sk_kweak "${K_TYPE[$i]}" "${K_BITS[$i]:-0}" # lib/sshkeys.sh: RSA < 3072
	if (($? < 2)); then
		KS=weak KC=y
		return
	fi
	if [[ ${K_PASS[$i]} == no ]]; then
		KS="no pass" KC=y
		((K_LOADED[i])) && KS="loaded"
		return
	fi
	((K_LOADED[i])) && KS=loaded
}

known_state() { # known index -> NS / NC
	NS=ok NC=g
	case ${N_FLAG[$1]} in
	changed) NS=changed NC=r ;;
	dup) NS=dup NC=y ;;
	revoked) NS=revoked NC=r ;;
	ca) NS=CA NC=d ;;
	esac
	if [[ $NS == ok ]]; then
		case ${N_HOSTS[$1]} in "|1|"* | "¦1¦"*) NS=hashed ;; esac
	fi
}

known_label() { # known index -> NL, the host shown in the list
	NL=${N_HOSTS[$1]}
	case $NL in "|1|"* | "¦1¦"*) NL="[hashed] line ${N_LINE[$1]}" ;; esac
}

item_key() { # sheet index -> IK, a host's identity for marks ("" = cannot be marked)
	IK=""
	[[ $1 == 0 ]] && ((! H_WILD[$2])) && IK="h:${H_ALIAS[$2]%% *}"
	return 0
}

cert_state() { # certificate index -> KS / KC
	KS=cert KC=g
	case ${C_ST[$1]} in
	expired) KS=expired KC=r ;;
	early) KS="not yet" KC=y ;;
	*) [[ -n ${C_DAYS[$1]} ]] && ((C_DAYS[$1] < 14)) && KS="${C_DAYS[$1]}d left" KC=y ;;
	esac
	return 0
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(HOST STATE VIA ADDRESS:36 KEY:20 TAGS:16 "JUMP HOST:18" SYSTEM:22 DISK:5:r FORWARDS:30) ;;
	1) COLH=(KEY STATE TYPE BITS:5:r AGE:6:r CHANGED:16 "USED BY:28" COMMENT:28) ;;
	2) COLH=(KEY AGENT TYPE COMMENT:28 "USED BY:28" FINGERPRINT:24) ;;
	3) COLH=(HOST STATE TYPE LINE:5:r "KEY ENDS WITH:14" MARKER:16) ;;
	4) COLH=(TUNNEL STATE KIND FORWARDS:36 THROUGH:20 STARTS:9 PID:7:r SINCE:19) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 a="" b="" k
	case $SHEET in
	0)
		[[ ${H_KIND[i]} != global ]] && ((! H_WILD[i])) &&
			a="${H_USER[i]:+${H_USER[i]}@}${H_HN[i]:-${H_ALIAS[i]%% *}}"
		[[ -n $a && -n ${H_PORT[i]} && ${H_PORT[i]} != 22 ]] && a+=":${H_PORT[i]}"
		b=${H_FWD[i]%"$SEP"}
		b=${b//"$SEP"/, }
		k=${H_ID[i]##*/}
		host_tags_all "$i"
		local os="" dp="" x=${H_FACT[i]:-}
		[[ -n $x ]] && os=${FX_OS[x]} dp=${FX_DP[x]:+${FX_DP[x]}%}
		ROWC=("$a" "${k% }" "$HT" "${H_JUMP[i]}" "$os" "$dp" "$b")
		;;
	1)
		key_age "$i"
		ROWC=("${K_BITS[i]}" "$KA" "${K_DATE[i]}" "${K_USED[i]}" "${K_CMT[i]}")
		;;
	2)
		for ((k = 0; k < ${#K_FP[@]}; k++)); do
			[[ -n ${G_FP[i]} && ${K_FP[k]} == "${G_FP[i]}" ]] || continue
			a=${K_CMT[k]} b=${K_USED[k]}
			break
		done
		ROWC=("$a" "$b" "${G_FP[i]#SHA256:}")
		;;
	3) ROWC=("${N_LINE[i]}" "…${N_TAIL[i]}" "${N_MARK[i]}") ;;
	4)
		[[ ${T_ALIVE[i]} == alive ]] && a=${T_PID[i]} b=${T_SINCE[i]}
		ROWC=("${T_SPEC[i]}" "${T_HOST[i]}" "${T_BOOT[i]:+by itself}" "$a" "$b")
		;;
	esac
}

host_tags_all() { # index -> HT: its tags, those of the config first, then those of hosts.conf
	local w
	HT=${H_TAGS[$1]:-}
	for w in ${H_FTAGS[$1]:-}; do [[ " $HT " == *" $w "* ]] || HT+="${HT:+ }$w"; done
}

key_age() { # index -> KA ("412d", "" unknown)
	KA=""
	[[ -n ${K_EPOCH[$1]:-} ]] && ((NOW > 0 && K_EPOCH[$1] > 0 && K_EPOCH[$1] <= NOW)) && KA="$(((NOW - K_EPOCH[$1]) / 86400))d"
	return 0
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i aux nocase=0
	CNT=("${#H_ALIAS[@]}" "${#K_NAME[@]}" "${#G_NAME[@]}" "${#N_LINE[@]}" "${#T_NAME[@]}")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if [[ $SSHOK == ok ]]; then
		case $SHEET in
		0)
			for ((i = 0; i < ${#H_ALIAS[@]}; i++)); do
				host_state "$i"
				aux=""
				[[ -n ${H_JUMP[$i]} ]] && aux=jump
				[[ -z $aux && -n ${H_PORT[$i]} && ${H_PORT[$i]} != 22 ]] && aux=":${H_PORT[$i]}"
				[[ -z $aux && -n ${H_FWD[$i]} ]] && aux=fwd
				host_tags_all "$i"
				add_row "$i" "${H_ALIAS[$i]}" "$HS" "$HC" "$aux" \
					"${H_ALIAS[$i]} ${H_HN[$i]} ${H_USER[$i]} ${H_JUMP[$i]} $HS${HT:+ tag:${HT// / tag:}}"
			done
			;;
		1)
			for ((i = 0; i < ${#K_NAME[@]}; i++)); do
				key_state "$i"
				sk_short "${K_TYPE[$i]}"
				[[ ${K_STATE[$i]} == cert ]] && ST=cert
				add_row "$i" "${K_NAME[$i]}" "$KS" "$KC" "$ST" "${K_NAME[$i]} ${K_CMT[$i]} ${K_TYPE[$i]} $KS ${K_USED[$i]}"
			done
			;;
		2)
			for ((i = 0; i < ${#G_NAME[@]}; i++)); do
				sk_short "${G_TYPE[$i]}"
				if ((G_ON[i])); then
					add_row "$i" "${G_NAME[$i]}" loaded g "$ST" "${G_NAME[$i]} ${G_TYPE[$i]} loaded"
				else
					add_row "$i" "${G_NAME[$i]}" "-" d "$ST" "${G_NAME[$i]} ${G_TYPE[$i]}"
				fi
			done
			;;
		3)
			for ((i = 0; i < ${#N_LINE[@]}; i++)); do
				known_state "$i"
				known_label "$i"
				sk_short "${N_TYPE[$i]}"
				add_row "$i" "$NL" "$NS" "$NC" "$ST" "${N_HOSTS[$i]} ${N_TYPE[$i]} $NS"
			done
			;;
		4)
			for ((i = 0; i < ${#T_NAME[@]}; i++)); do
				if [[ ${T_ALIVE[$i]} == alive ]]; then
					add_row "$i" "${T_NAME[$i]}" alive g "${T_KIND[$i]}" "${T_NAME[$i]} ${T_SPEC[$i]} ${T_HOST[$i]} alive"
				else
					add_row "$i" "${T_NAME[$i]}" stopped d "${T_KIND[$i]}" "${T_NAME[$i]} ${T_SPEC[$i]} ${T_HOST[$i]} stopped"
				fi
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

prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=refresh
	[[ $SSHOK == ok ]] || {
		PRIM=retry
		return
	}
	if ! sel_gi; then
		case $SHEET in
		0) PRIM="new host" ;;
		1) PRIM="new key" ;;
		2) if [[ $AGENT == none ]]; then PRIM="start agent"; else PRIM=refresh; fi ;;
		3) PRIM="add a host key" ;;
		4) PRIM="new tunnel" ;;
		esac
		return
	fi
	case $SHEET in
	0) if ((H_WILD[GI])); then PRIM=view; else PRIM=connect; fi ;;
	1) if [[ ${K_STATE[$GI]} == orphan ]]; then PRIM="make .pub"; else PRIM="view key"; fi ;;
	2)
		if [[ $AGENT == none ]]; then
			PRIM="start agent"
		elif ((G_ON[GI])); then
			PRIM="remove from agent"
		else
			PRIM="add to agent"
		fi
		;;
	3) PRIM=view ;;
	4) if [[ ${T_ALIVE[$GI]} == alive ]]; then PRIM=stop; else PRIM=start; fi ;;
	esac
}

# --- Details ------------------------------------------------------------------
det_missing() {
	if [[ $SSHOK == pending ]]; then
		det_head "ssh"
		DL+=("${TX}Reading ~/.ssh…${R}")
		return
	fi
	det_head "ssh not found"
	dl_wrap "$TX" "No ssh client on PATH. Install OpenSSH, then press r."
	DL+=("")
	DL+=("${DI}Debian/Ubuntu  sudo apt install openssh-client${R}")
	DL+=("${DI}Fedora/RHEL    sudo dnf install openssh-clients${R}")
	DL+=("${DI}Alpine         sudo apk add openssh-client${R}")
	DL+=("${DI}macOS          built in${R}")
	DL+=("${DI}Windows        Git for Windows ships ssh${R}")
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
	0)
		DL+=("${DI}no hosts in the config${R}")
		DL+=("")
		dl_wrap "$TX" "Add one with i: an alias, the address, user, port and key. Enter then connects with just the alias."
		DL+=("")
		dl_keys "i|new host"
		;;
	1)
		DL+=("${DI}no keys in ${SSH_DIR}${R}")
		DL+=("")
		dl_wrap "$TX" "Generate one with i (ed25519 recommended), then K on a host copies it there."
		DL+=("")
		dl_keys "i|new key"
		;;
	2) det_agent_head ;;
	3)
		DL+=("${DI}no known hosts yet${R}")
		DL+=("")
		dl_wrap "$TX" "ssh adds a host here the first time you accept its key. i fetches and shows a host's key first (ssh-keyscan)."
		DL+=("")
		dl_keys "i|add a host key"
		;;
	4)
		DL+=("${DI}no tunnels${R}")
		DL+=("")
		dl_wrap "$TX" "i makes a local (-L), remote (-R) or SOCKS (-D) forward through a host. It keeps running after you leave; Enter stops it."
		DL+=("")
		dl_keys "i|new tunnel"
		;;
	esac
}

jump_chain() { # host index -> JC, "a → b → target"
	local j=$1 hop n=0 k found first
	JC=${H_ALIAS[$j]%% *}
	hop=${H_JUMP[$j]}
	while [[ -n $hop && $hop != none ]] && ((n < 6)); do
		JC="${hop} → ${JC}"
		n=$((n + 1))
		found=""
		hop_split "${hop%%,*}"
		first=$HP_HOST
		for ((k = 0; k < ${#H_ALIAS[@]}; k++)); do
			[[ " ${H_ALIAS[$k]} " == *" $first "* && ${H_WILD[$k]} == 0 ]] && found=$k && break
		done
		[[ -n $found ]] || break
		hop=${H_JUMP[$found]}
	done
}

dot_line() { # label code text : "label    ● text", the dot in the state color (text fitted)
	local lbl v dlv
	printf -v lbl '%-9s' "$1"
	dot_of "$2"
	ctl_clean dlv "$3"
	fit_to v "$dlv" $((DET_W - 11))
	DL+=("${DI}${lbl}${R}${DC}${DG}${R} ${MU}${v}${R}")
}

det_host_keys() { # host index : each key file it offers, with its type and state
	# Keys found in ~/.ssh get a state dot; when an IdentityFile matched
	# none (or not all) of them, the raw paths are listed as well.
	local k lbl=key nid=0 nk=0 id
	for id in ${H_ID[$1]}; do nid=$((nid + 1)); done
	for k in ${H_KEYS[$1]:-}; do
		key_state "$k"
		sk_short "${K_TYPE[$k]}"
		dot_line "$lbl" "$KC" "${K_NAME[$k]} · $ST${K_BITS[$k]:+ ${K_BITS[$k]}} · $KS"
		lbl=""
		nk=$((nk + 1))
	done
	((nk < nid)) && det_list "${lbl:-file}" "${H_ID[$1]}" " "
	return 0
}

det_host_tunnels() { # host index : its config forwards and the saved tunnels through it
	local i=$1 k a=${H_ALIAS[$1]%% *} c lbl=tunnel
	[[ -n ${H_FWD[$i]} ]] || {
		for ((k = 0; k < ${#T_NAME[@]}; k++)); do [[ ${T_HOST[$k]} == "$a" && ${T_KIND[$k]} != cfg ]] && break; done
		((k < ${#T_NAME[@]})) || return 0
	}
	det_sub "forwards"
	[[ -n ${H_FWD[$i]} ]] && det_list config "${H_FWD[$i]%"$SEP"}" "$SEP"
	for ((k = 0; k < ${#T_NAME[@]}; k++)); do
		[[ ${T_HOST[$k]} == "$a" && ${T_KIND[$k]} != cfg ]] || continue
		c=d
		[[ ${T_ALIVE[$k]} == alive ]] && c=g
		dot_line "$lbl" "$c" "${T_NAME[$k]} · -${T_KIND[$k]} ${T_SPEC[$k]}"
		lbl=""
	done
	return 0
}

det_host() {
	local i=$1 v
	host_state "$i"
	det_head "${H_ALIAS[$i]}"
	det_state "$HC" "$HS"
	if reach_of "${H_ALIAS[$i]%% *}"; then dl_wrap "$MU" "$RM"; fi
	if [[ ${H_KIND[$i]} == host && ${H_WILD[$i]} == 0 ]]; then
		v=${H_HN[$i]:-${H_ALIAS[$i]%% *}}
		det_field address "${H_USER[$i]:+${H_USER[$i]}@}${v}:${H_PORT[$i]:-22}"
	elif [[ ${H_KIND[$i]} == global ]]; then
		dl_wrap "$DI" "Options before the first Host line apply to every host."
	else
		dl_wrap "$DI" "Applies to every host it matches. The first value wins, so keep it below specific hosts."
	fi
	if [[ -n ${H_JUMP[$i]} ]]; then
		jump_chain "$i"
		det_field via "$JC"
	fi
	[[ -n ${H_TAGS[i]:-} ]] && det_field tags "${H_TAGS[$i]}"
	[[ -n ${H_FTAGS[i]:-} ]] && det_field fleet "${H_FTAGS[$i]}"
	[[ -n ${H_VIA[i]:-} ]] && det_list "hop for" "${H_VIA[$i]}" " "
	if [[ -n ${H_ID[$i]}${H_FA[$i]} ]]; then
		det_sub "auth"
		det_host_keys "$i"
		((H_IDOK[i])) || DL+=("${RE}key file missing${R}")
		[[ -n ${H_FA[$i]} ]] && det_field agent "forward ${H_FA[$i]}"
	fi
	det_host_tunnels "$i"
	if [[ -n ${H_OPTS[$i]} ]]; then
		det_sub "options"
		det_list "" "${H_OPTS[$i]%"$SEP"}" "$SEP"
	fi
	det_facts "$i"
	det_audit "$i" ""
	det_sub "source"
	v=${H_FILE[$i]}
	[[ $v == "$SSH_DIR/"* ]] && v="~/.ssh/${v#"$SSH_DIR"/}"
	det_field file "$v:${H_LINE[$i]}"
	cta_mark
	if ((H_WILD[i])); then
		dl_cta "$HC" "$HS" "view"
		[[ ${H_KIND[$i]} == global ]] || dl_keys "e|edit" "v|ssh -G" "d|remove"
		[[ ${H_KIND[$i]} == global ]] && dl_keys "v|view"
	else
		dl_cta "$HC" "$HS" "connect"
		dl_keys "T|test" "X|run" "F|facts" "f|files" "t|tags" "K|copy key" "e|edit" "C|copy" "n|rename" "d|remove" "v|ssh -G" "y|yank"
	fi
}

det_facts() { # host index : what it answered to F
	local x=${H_FACT[$1]:-} now=${EPOCHSECONDS:-$NOW} p
	[[ -n $x ]] || return 0
	span_of $((now - FX_T[x]))
	det_sub "facts · $SPN ago"
	det_field system "${FX_OS[$x]:-?}"
	det_field kernel "${FX_KRN[$x]:-?}"
	if [[ -n ${FX_UP[$x]} ]]; then
		span_of "${FX_UP[$x]}"
		det_field up "$SPN"
	fi
	[[ -n ${FX_LOAD[$x]} ]] && det_field load "${FX_LOAD[$x]}${FX_CPU[$x]:+ on ${FX_CPU[$x]} CPU(s)}"
	if [[ -n ${FX_MT[$x]} ]] && ((FX_MT[x] > 0)); then
		kb_human "${FX_MT[$x]}"
		if [[ -n ${FX_MA[$x]} ]] && ((FX_MA[x] <= FX_MT[x])); then
			p=$(((FX_MT[x] - FX_MA[x]) * 100 / FX_MT[x]))
			det_meter_row memory "$p" "$p % of $KBH"
		else det_field memory "$KBH"; fi
	fi
	if [[ -n ${FX_DT[$x]} ]]; then
		kb_human "${FX_DT[$x]}"
		det_meter_row "disk /" "${FX_DP[$x]}" "${FX_DP[$x]} % of $KBH"
	fi
}

det_audit() { # host index or -1, key name : its findings
	local k c n=0
	for ((k = 0; k < ${#AU_L[@]}; k++)); do
		[[ ${AU_H[$k]} == "$1" && ($1 != -1 || ${AU_N[$k]} == "$2") ]] || continue
		((n)) || det_sub "audit"
		n=1
		case ${AU_L[$k]} in crit) c=$RE ;; warn) c=$YE ;; *) c=$DI ;; esac
		dl_wrap "$c" "${AU_T[$k]}"
	done
	return 0
}

det_key_tunnels() { # key index : saved tunnels that run through a host using this key
	local k h list=""
	[[ -n ${K_USED[$1]} ]] || return 0
	for ((k = 0; k < ${#T_NAME[@]}; k++)); do
		for h in ${K_USED[$1]}; do
			[[ ${T_HOST[$k]} == "$h" ]] && list+="${list:+ }${T_NAME[$k]}" && break
		done
	done
	[[ -n $list ]] && det_list tunnels "$list" " "
	return 0
}

det_key() {
	local i=$1
	key_state "$i"
	det_head "${K_NAME[$i]}"
	det_state "$KC" "$KS"
	if [[ ${K_STATE[$i]} == cert ]]; then
		det_cert "${K_CERT[$i]:-}"
		det_audit -1 "${K_NAME[$i]}"
		cta_mark
		dl_cta "$KC" "$KS" "view"
		dl_keys "v|view" "y|copy" "d|remove"
		return
	fi
	det_sub "key"
	det_field type "${K_TYPE[$i]:-?}${K_BITS[$i]:+ ${K_BITS[$i]} bits}"
	[[ -n ${K_FP[$i]} ]] && det_field sha256 "${K_FP[$i]#SHA256:}"
	[[ -n ${K_CMT[$i]} ]] && det_field comment "${K_CMT[$i]}"
	case ${K_PASS[$i]} in
	yes) det_field secret "passphrase set" ;;
	no) det_field secret "no passphrase (P sets one)" ;;
	esac
	if on_win; then
		det_field perms "Windows ACLs (x locks down)"
	elif [[ -n ${K_PERM[$i]} ]]; then
		det_field perms "${K_PERM[$i]}"
	fi
	[[ -n ${K_DATE[$i]} ]] && det_field changed "${K_DATE[$i]}"
	key_age "$i"
	[[ -n $KA ]] && det_field age "${KA%d} days (file date)"
	if [[ -n ${K_CERT[$i]:-} ]]; then
		local ks=$KS kc=$KC
		cert_state "${K_CERT[$i]}"
		dot_line cert "$KC" "${C_KIND[${K_CERT[$i]}]} · $KS"
		KS=$ks KC=$kc
	fi
	[[ -n ${K_PRIV[$i]} ]] && det_field file "${K_PRIV[$i]}"
	[[ -n ${K_PUB[$i]} ]] && det_field public "${K_PUB[$i]}"
	det_sub "used by"
	if ((K_LOADED[i])); then det_field agent "loaded"; else det_field agent "not loaded"; fi
	det_list hosts "${K_ALL[$i]:-${K_USED[$i]}}" " "
	det_key_tunnels "$i"
	case $KS in
	weak) DL+=("${YE}RSA under 3072 bits: make a new ed25519 key${R}") ;;
	dsa) DL+=("${RE}DSA keys are no longer accepted by OpenSSH${R}") ;;
	perms) DL+=("${RE}readable by others: ssh refuses it (x fixes)${R}") ;;
	"no .pub") DL+=("${YE}public half missing: Enter rebuilds it${R}") ;;
	*) det_audit -1 "${K_NAME[$i]}" ;;
	esac
	cta_mark
	if [[ ${K_STATE[$i]} == orphan ]]; then
		dl_cta "$KC" "$KS" "make .pub"
	else
		dl_cta "$KC" "$KS" "view key"
	fi
	if [[ ${K_STATE[$i]} == pubonly ]]; then
		dl_keys "y|copy pub" "n|rename" "d|remove" "v|view"
	else
		dl_keys "y|copy pub" "P|passphrase" "e|comment" "n|rename" "S|sign" "R|replace" "x|fix perms" "d|remove"
	fi
}

det_cert() { # certificate index
	local c=$1 v
	det_sub "certificate"
	[[ -n $c ]] || {
		dl_wrap "$YE" "ssh-keygen cannot read it."
		return
	}
	det_field for "${C_KIND[$c]}"
	det_list names "${C_WHO[$c]}" ", "
	[[ -n ${C_WHO[$c]} ]] || dl_wrap "$YE" "No names in it: it is valid for every account or host."
	v=${C_TO[$c]/T/ }
	det_field until "${v%:*}${C_DAYS[$c]:+ (${C_DAYS[$c]} days)}"
	[[ -n ${C_FROM[$c]} ]] && v=${C_FROM[$c]/T/ } && det_field from "${v%:*}"
	det_field identity "${C_ID[$c]}"
	det_field serial "${C_SERIAL[$c]}"
	det_field CA "${C_CA[$c]/SHA256:/}"
	[[ -n ${C_OPT[$c]} ]] && det_list allows "${C_OPT[$c]}" ", "
	return 0
}

det_agent_head() {
	case $AGENT in
	on) det_field agent "running, ${#A_FP[@]} key(s)" ;;
	empty) det_field agent "running, no keys" ;;
	*) DL+=("${YE}no agent reachable (SSH_AUTH_SOCK)${R}") ;;
	esac
	if on_win; then
		case $WIN_AGENT in
		running) det_field windows "agent service running" ;;
		stopped) det_field windows "agent service stopped" ;;
		esac
		[[ -n $WIN_AGENT && $WIN_AGENT != absent ]] &&
			dl_wrap "$DI" "Git Bash's ssh cannot use the Windows agent service; this sheet manages the agent your shell can reach."
	fi
	if [[ $AGENT == none ]]; then
		DL+=("")
		dl_wrap "$TX" "a starts one for this session (saved in ~/.ssh/agent.env); A adds an autostart block to your shell profile."
		DL+=("")
		dl_keys "a|start agent" "A|autostart"
	fi
}

det_agentrow() {
	local i=$1 k=${G_KEY[$1]}
	det_head "${G_NAME[$i]}"
	if ((G_ON[i])); then det_state g "loaded"; else det_state d "not loaded"; fi
	det_field type "${G_TYPE[$i]:-?}"
	[[ -n ${G_FP[$i]} ]] && det_field sha256 "${G_FP[$i]#SHA256:}"
	if ((k >= 0)); then
		det_field file "${K_PRIV[$k]}"
		[[ ${K_PASS[$k]} == yes ]] && det_field secret "passphrase (asked once)"
		[[ -n ${K_CMT[$k]} ]] && det_field comment "${K_CMT[$k]}"
		det_list hosts "${K_USED[$k]}" " "
	else
		det_field file "not in ~/.ssh (added from elsewhere)"
	fi
	cta_mark
	if [[ $AGENT == none ]]; then
		dl_cta d "no agent" "start agent"
		dl_keys "a|start agent" "A|autostart"
	elif ((G_ON[i])); then
		dl_cta g loaded "remove"
		dl_keys "c|clear all" "a|add all" "A|autostart" "v|list"
	else
		dl_cta d "not loaded" "add"
		dl_keys "a|add all" "c|clear all" "A|autostart" "v|list"
	fi
}

det_known() {
	local i=$1
	known_state "$i"
	known_label "$i"
	det_head "$NL"
	det_state "$NC" "$NS"
	if [[ $NS == hashed ]]; then
		det_field hosts "hashed (ssh-keygen -F finds it)"
	else
		det_list hosts "${N_HOSTS[$i]}" ","
	fi
	det_field type "${N_TYPE[$i]}"
	det_field key "…${N_TAIL[$i]}"
	[[ -n ${N_MARK[$i]} ]] && det_field marker "${N_MARK[$i]}"
	det_field line "${N_LINE[$i]} of ${KNOWN_FILE##*/}"
	case $NS in
	changed) DL+=("${RE}same host, another key: the host changed or a line is stale${R}") ;;
	dup) DL+=("${YE}duplicate line: safe to remove${R}") ;;
	esac
	# The whole file at a glance (counted once per scan in derive).
	if ((${#N_LINE[@]} > 1)); then
		det_sub "${KNOWN_FILE##*/} · ${#N_LINE[@]} lines"
		det_stack lines "ok|$NK_OK|g|$NK_OK" "hashed|$NK_HASH|c|$NK_HASH" "dup|$NK_DUP|y|$NK_DUP" \
			"bad|$NK_BAD|r|$NK_BAD" "CA|$NK_CA|d|$NK_CA"
		det_stack types "ed25519|$NK_ED|g|$NK_ED" "ecdsa|$NK_EC|c|$NK_EC" "rsa|$NK_RSA|y|$NK_RSA" \
			"other|$NK_OTHER|d|$NK_OTHER"
	fi
	cta_mark
	dl_cta "$NC" "$NS" "view"
	dl_keys "d|remove" "i|add" "H|hash all" "v|view"
}

det_tunnel() {
	local i=$1
	det_head "${T_NAME[$i]}"
	if [[ ${T_ALIVE[$i]} == alive ]]; then det_state g "alive"; else det_state d "stopped"; fi
	case ${T_KIND[$i]} in
	L) det_field kind "local -L (here to there)" ;;
	R) det_field kind "remote -R (there to here)" ;;
	D) det_field kind "SOCKS -D (proxy)" ;;
	cfg) det_field kind "forwards in the config" ;;
	esac
	det_field spec "${T_SPEC[$i]}"
	det_field via "${T_HOST[$i]}"
	local k
	for ((k = 0; k < ${#H_ALIAS[@]}; k++)); do
		[[ " ${H_ALIAS[$k]} " == *" ${T_HOST[$i]} "* && ${H_WILD[$k]} == 0 ]] || continue
		det_field address "${H_USER[$k]:+${H_USER[$k]}@}${H_HN[$k]:-${T_HOST[$i]}}:${H_PORT[$k]:-22}"
		host_state "$k"
		dot_line host "$HC" "$HS"
		break
	done
	[[ -n ${T_PID[$i]} && ${T_ALIVE[$i]} == alive ]] && det_field pid "${T_PID[$i]}"
	[[ -n ${T_SINCE[$i]} && ${T_ALIVE[$i]} == alive ]] && det_field since "${T_SINCE[$i]}"
	det_field saved "${T_SRC[$i]}"
	if [[ -n ${T_BOOT[$i]:-} ]]; then
		boot_kind
		case $BK in
		systemd) det_field starts "by itself (systemd user service)" ;;
		launchd) det_field starts "by itself at login (launchd)" ;;
		*) det_field starts "by itself at logon (Task Scheduler)" ;;
		esac
	fi
	cta_mark
	if [[ ${T_ALIVE[$i]} == alive ]]; then
		dl_cta g alive "stop"
		dl_keys "T|test" "A|auto start" "v|log" "d|remove"
	else
		dl_cta d stopped "start"
		dl_keys "A|auto start" "v|log" "d|remove"
	fi
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $SSHOK != ok ]]; then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_host "$GI" ;;
	1) det_key "$GI" ;;
	2) det_agentrow "$GI" ;;
	3) det_known "$GI" ;;
	4) det_tunnel "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("T|test" "i|new" "e|edit" "X|run" "F|facts" "f|files" "t|tags" "Space|mark" "K|copy key" "d|remove" "R|test all" "V|audit" "C|copy" "n|rename" "v|view" "y|yank") ;;
	1) KK=("i|new" "P|passphrase" "S|sign" "R|replace" "x|fix perms" "d|remove" "y|copy pub" "n|rename" "e|comment" "v|view" "V|audit") ;;
	2) KK=("a|start/add all" "c|clear" "A|autostart" "v|list") ;;
	3) KK=("i|add" "d|remove" "H|hash" "v|view") ;;
	4) KK=("i|new" "d|remove" "T|test" "A|auto start" "v|log") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} logs in  ${R}${YE}●${R}${DI} needs a key  ${R}${RE}●${R}${DI} down / bad${R}"
		ST_P="  ● logs in  ● needs a key  ● down / bad"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} attention  ${R}${RE}●${R}${DI} unusable${R}"
		ST_P="  ● ok  ● attention  ● unusable"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} loaded  ${R}${DI}○ not loaded${R}"
		ST_P="  ● loaded  ○ not loaded"
		;;
	3)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} duplicate  ${R}${RE}●${R}${DI} changed key${R}"
		ST_P="  ● ok  ● duplicate  ● changed key"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} alive  ${R}${DI}○ stopped${R}"
		ST_P="  ● alive  ○ stopped"
		;;
	esac
}

sheet_counts() {
	local n=0 i
	case $SHEET in
	0)
		for ((i = 0; i < ${#RC_S[@]}; i++)); do [[ ${RC_S[$i]} == ok ]] && n=$((n + 1)); done
		CNP="${COUNT} shown  ·  ${n} log in"
		;;
	1)
		for ((i = 0; i < ${#K_LOADED[@]}; i++)); do ((K_LOADED[i])) && n=$((n + 1)); done
		CNP="${COUNT} shown  ·  ${n} in agent"
		;;
	2) CNP="${COUNT} shown  ·  ${#A_FP[@]} loaded" ;;
	3)
		for ((i = 0; i < ${#N_FLAG[@]}; i++)); do [[ ${N_FLAG[$i]} == changed ]] && n=$((n + 1)); done
		CNP="${COUNT} shown  ·  ${n} changed"
		;;
	*)
		for ((i = 0; i < ${#T_ALIVE[@]}; i++)); do [[ ${T_ALIVE[$i]} == alive ]] && n=$((n + 1)); done
		CNP="${COUNT} shown  ·  ${n} alive"
		;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local v=${SSH_VER#OpenSSH_} ag
	v=${v%%p*}
	case $SSHOK in
	ok)
		case $AGENT in
		on) ag="agent ${#A_FP[@]} key(s)" ;;
		empty) ag="agent empty" ;;
		*) ag="no agent" ;;
		esac
		if [[ -n $CFG_ERR ]]; then
			H2P="OpenSSH ${v}  ·  config error"
			H2="${DI}OpenSSH ${v}  ·  ${R}${RE}config error${R}"
		elif [[ $AGENT == none ]]; then
			H2P="OpenSSH ${v}  ·  ${ag}"
			H2="${DI}OpenSSH ${v}  ·  ${R}${YE}${ag}${R}"
		else
			H2P="OpenSSH ${v}  ·  ${ag}"
			H2="${DI}OpenSSH ${v}  ·  ${R}${GR}${ag}${R}"
		fi
		;;
	pending)
		H2P="ssh …"
		H2="${DI}${H2P}${R}"
		;;
	*)
		H2P="ssh not found"
		H2="${RE}${H2P}${R}"
		;;
	esac
}

empty_msg() {
	case $SSHOK in
	ok) if [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; else EMSG="nothing here — i adds one"; fi ;;
	pending) EMSG="reading ~/.ssh…" ;;
	*) EMSG="ssh not found — install OpenSSH, then press r" ;;
	esac
}

on_return() { start_scan; }

cmd_label() { # cmd... -> SHOWN, as the user would type it
	local w
	case $1 in
	ssh_x)
		shift
		set -- ssh ${SSH_F[@]+"${SSH_F[@]}"} "$@"
		;;
	hosts_run)
		shift
		w=$1
		shift
		cmd_label ssh HOST "$w"
		SHOWN+="   # HOST = $*"
		return
		;;
	ssh_scp) set -- scp -r -p "$2" "$3" ;;
	ssh_rsync) set -- rsync -rlpt --partial --progress "$2" "$3" ;;
	schtasks_x)
		shift
		set -- schtasks "$@"
		;;
	in_ssh_dir)
		shift
		set -- "$@"
		;;
	esac
	SHOWN=""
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}5${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R} ${DI}·${R} ${B}r${R}          search ${DI}·${R} refresh"
		""
		"${A}hosts${R}          ${B}i${R} new ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}C${R} copy ${DI}·${R} ${B}n${R} rename ${DI}·${R} ${B}d${R} remove"
		"               ${B}T${R} test ${DI}·${R} ${B}R${R} test all ${DI}·${R} ${B}K${R} copy a key there"
		"               ${B}Space${R} ${B}a${R} mark ${DI}·${R} ${B}X${R} run a command ${DI}·${R} ${B}F${R} facts ${DI}·${R} ${B}t${R} tags"
		"               ${B}f${R} copy files ${DI}·${R} ${B}V${R} audit (risky settings)"
		"               ${B}v${R} effective config ${DI}·${R} ${B}y${R} copy the ssh command"
		"${A}keys${R}           ${B}i${R} generate ${DI}·${R} ${B}P${R} passphrase ${DI}·${R} ${B}e${R} comment"
		"               ${B}n${R} rename ${DI}·${R} ${B}x${R} fix perms ${DI}·${R} ${B}y${R} copy pub ${DI}·${R} ${B}d${R} trash"
		"               ${B}S${R} sign (certificate) ${DI}·${R} ${B}R${R} replace on every host"
		"${A}agent${R}          ${B}Enter${R} add/remove ${DI}·${R} ${B}a${R} start / add all ${DI}·${R} ${B}c${R} clear"
		"               ${B}A${R} autostart in your shell profile"
		"${A}known hosts${R}    ${B}i${R} add (keyscan) ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}H${R} hash all"
		"${A}tunnels${R}        ${B}i${R} new -L/-R/-D ${DI}·${R} ${B}Enter${R} start/stop ${DI}·${R} ${B}T${R} test"
		"               ${B}A${R} start by itself (login or boot)"
		"${A}edits${R}          keep other lines, back up first, pass ssh -G"
		""
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}?${R}              toggle this help"
		"${leave[@]}"
		""
		"${DI}mouse${R}          click to select · click again for Enter"
		"${DI}               wheel to scroll · click a tab to switch${R}"
		""
	)
	help_box
}

# --- Config writer: lossless, one block at a time ------------------------------
# CL holds the file's lines exactly as read (a CR stays on its line), CL_NL
# says whether the last line ended with a newline and EOL is what new lines
# end with (CR on a CRLF file). Only the edited lines change.
CL=()
CL_NL=1
EOL=""
cfg_load() { # file -> CL / CL_NL / EOL
	local raw
	CL=()
	CL_NL=1
	EOL=""
	[[ -e $1 ]] || return 0
	while IFS= read -r raw; do CL+=("$raw"); done <"$1"
	if [[ -n $raw ]]; then
		CL+=("$raw")
		CL_NL=0
	fi
	((${#CL[@]})) && [[ ${CL[0]} == *$'\r' ]] && EOL=$'\r'
	return 0
}

kw_of() { # line -> KW (host | match | other) and KV (the value)
	local t key
	trim_to t "${1%$'\r'}"
	KW=other KV=""
	key=${t%%[[:space:]=]*}
	case $key in
	[Hh][Oo][Ss][Tt]) KW=host ;;
	[Mm][Aa][Tt][Cc][Hh]) KW=match ;;
	*) return 0 ;;
	esac
	KV=${t#"$key"}
	KV=${KV#"${KV%%[![:space:]]*}"}
	KV=${KV#=}
	trim_to KV "$KV"
}

blk_range() { # host-line (1-based) -> BS / BE: the block with its comments above
	local L=$1 j n=${#CL[@]} t
	BS=$L BE=$L
	for ((j = L + 1; j <= n; j++)); do
		kw_of "${CL[$((j - 1))]}"
		[[ $KW == other ]] || break
		trim_to t "${CL[$((j - 1))]%$'\r'}"
		[[ -n $t && $t != \#* ]] && BE=$j
	done
	for ((j = L - 1; j >= 1; j--)); do
		trim_to t "${CL[$((j - 1))]%$'\r'}"
		[[ $t == \#* ]] || break
		BS=$j
	done
}

cl_cut() { # from to (1-based, inclusive) : remove those lines from CL
	local -a out=()
	local i
	for ((i = 0; i < ${#CL[@]}; i++)); do
		((i + 1 >= $1 && i + 1 <= $2)) && continue
		out+=("${CL[$i]}")
	done
	CL=(${out[@]+"${out[@]}"})
}

cl_put() { # before (1-based; count+1 appends) line... : insert lines into CL
	local at=$1 i
	shift
	local -a out=()
	for ((i = 0; i < ${#CL[@]}; i++)); do
		((i + 1 == at)) && out+=("$@")
		out+=("${CL[$i]}")
	done
	((at > ${#CL[@]})) && out+=("$@")
	CL=(${out[@]+"${out[@]}"})
}

block_check() { # file line alias : CL loaded and still holding that block
	cfg_load "$1"
	block_at "$2" "$3"
}

block_at() { # line alias : CL still holds that block
	kw_of "${CL[$(($1 - 1))]:-}"
	[[ $KW != other && ($KV == "$2" || "match $KV" == "$2") ]] && return 0
	printf '\n  %sThe config changed since it was read — press r and try again.%s\n' "$YE" "$R"
	return 1
}

stamp() { STAMP=$(date +%Y%m%d-%H%M%S); }

cfg_save() { # file : CL -> file. Temp file, ssh -G check, backup, then replace.
	local f=$1 tmp err i n=${#CL[@]} b bak
	local -a old=()
	gate "write $f" || return 1
	tmp="$f.tmp.$$"
	(umask 077 && : >"$tmp") || {
		printf '  %scannot write next to %s%s\n' "$RE" "$f" "$R"
		return 1
	}
	{
		for ((i = 0; i < n; i++)); do
			if ((i == n - 1 && ! CL_NL)); then printf '%s' "${CL[$i]}"; else printf '%s\n' "${CL[$i]}"; fi
		done
	} >"$tmp"
	if ! err=$(ssh -G -F "$tmp" cli-toolbox-check 2>&1 >/dev/null); then
		printf '\n  %sssh rejects the result — nothing was written:%s\n  %s\n' "$RE" "$R" "${err%%$'\n'*}"
		rm -f -- "$tmp"
		return 2
	fi
	if [[ -e $f ]]; then
		stamp
		# Never beside an included file: "Include config.d/*" would read the backup too.
		bak=$f
		if [[ $f != "$SSH_CFG" ]]; then
			bak=${f#"$SSH_DIR"/}
			bak="$SSH_DIR/${bak//[^A-Za-z0-9._-]/-}"
		fi
		cp -p -- "$f" "$bak.bak-$STAMP" 2>/dev/null && printf '  %sbackup  %s%s\n' "$DI" "${bak##*/}.bak-$STAMP" "$R"
		# Keep the newest 10 backups.
		for b in "$bak".bak-*; do [[ -e $b ]] && old+=("$b"); done
		for ((i = 0; i + 10 < ${#old[@]}; i++)); do rm -f -- "${old[$i]}"; done
	fi
	if [[ -L $f ]]; then
		cat -- "$tmp" >"$f" && rm -f -- "$tmp" # keep the link, write its target
	else
		mv -f -- "$tmp" "$f"
	fi || {
		act_log 1 "write $f"
		return 1
	}
	act_log 0 "write $f"
	chmod 600 "$f" 2>/dev/null
	printf '  %swritten %s%s\n' "$GR" "$f" "$R"
	return 0
}

ensure_dir() { # ~/.ssh exists and is private
	[[ -d $SSH_DIR || -n $GATE ]] && return 0
	mkdir -p -- "$SSH_DIR" && chmod 700 "$SSH_DIR"
}

tilde_of() { # path -> TP, ~/… when under $HOME
	TP=$1
	[[ -n ${HOME:-} && $TP == "$HOME/"* ]] && TP="~/${TP#"$HOME"/}"
}

alias_taken() { # alias : 0 when some Host line already names it
	local i a
	for ((i = 0; i < ${#H_ALIAS[@]}; i++)); do
		for a in ${H_ALIAS[$i]}; do [[ $a == "$1" ]] && return 0; done
	done
	return 1
}

alias_ok() { # alias : 0 when usable as a new alias (prints why not)
	case $1 in
	"" | *[[:space:]]* | *[\*\?\!,\"\'\#]*)
		printf '\n  %s"%s" cannot be an alias (no spaces, wildcards, quotes or commas).%s\n' "$YE" "$1" "$R"
		return 1
		;;
	esac
	if alias_taken "$1"; then
		printf '\n  %s"%s" is already a Host in the config.%s\n' "$YE" "$1" "$R"
		return 1
	fi
	return 0
}

file_ok() { # name : a plain file name for ~/.ssh
	case $1 in "" | */* | .* | *[[:space:]]* | *\\*) return 1 ;; esac
	return 0
}

pick_key() { # prompt default-index -> PK (private key path) ; PKN its list number
	local i n=0 a
	PK=""
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		[[ -n ${K_PRIV[$i]} ]] || continue
		n=$((n + 1))
		sk_short "${K_TYPE[$i]}"
		printf '    %s%2d)%s %-24s %s%s%s\n' "$B" "$n" "$R" "${K_NAME[$i]}" "$DI" "$ST${K_CMT[$i]:+  ${K_CMT[$i]}}" "$R"
	done
	((n)) || printf '    %s(no keys yet — i on the KEYS sheet makes one)%s\n' "$DI" "$R"
	ask a "$1" "${2:-}"
	[[ -z $a ]] && return 1
	if [[ $a =~ ^[0-9]+$ ]]; then
		n=0
		for ((i = 0; i < ${#K_NAME[@]}; i++)); do
			[[ -n ${K_PRIV[$i]} ]] || continue
			n=$((n + 1))
			((n == a)) && PK=${K_PRIV[$i]} && return 0
		done
		return 1
	fi
	exp_home "$a"
	PK=$EP
	return 0
}

key_num() { # private path -> KN, its number in pick_key's list ("" = none)
	local i n=0
	KN=""
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		[[ -n ${K_PRIV[$i]} ]] || continue
		n=$((n + 1))
		[[ ${K_PRIV[$i]} == "$1" ]] && KN=$n && return 0
	done
}

cancelled() { # message
	printf '\n  cancelled.\n'
	term_close "${1:-cancelled}"
}

# --- Hosts -----------------------------------------------------------------------
host_live() { # form hook of host_new: the key fields only when they apply
	if [[ $key == "another file" ]]; then form_off kpath 0; else form_off kpath 1; fi
	if [[ $key == "ssh's defaults" ]]; then form_off only 1; else form_off only 0; fi
	FORM_NOTES=("Written to $SSH_CFG, above any \"Host *\" block (the first value wins).")
}

host_check() { # form check of host_new
	local why
	[[ -n $alias ]] || {
		form_bad alias "an alias is needed"
		return 1
	}
	why=$(alias_ok "$alias") || {
		strip_to why "$why"
		why=${why//$'\n'/ }
		form_bad alias "${why#"${why%%[![:space:]]*}"}"
		return 1
	}
	[[ $hn != *[[:space:]]* ]] || {
		form_bad hn "a host name has no spaces"
		return 1
	}
	[[ $port =~ ^[0-9]{1,5}$ ]] && ((10#$port >= 1 && 10#$port <= 65535)) || {
		form_bad port "\"$port\" is not a port"
		return 1
	}
	[[ $key != "another file" || -n $kpath ]] || {
		form_bad kpath "which file?"
		return 1
	}
}

host_new() {
	local alias hn user port id="" jump opt k file=$SSH_CFG at i key kpath only fwd alive more
	local -a bl=() extra=()
	term_open "New host"
	k="ssh's defaults"
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do [[ -n ${K_PRIV[$i]} ]] && k+="|${K_NAME[$i]}"; done
	form_new
	form_add alias alias text "" "you will type: ssh <alias>"
	form_add hn HostName text "" "IP or DNS name; empty = the alias"
	form_add user User text "${USER:-${USERNAME:-}}"
	form_add port Port text 22
	form_add key key pick "" "the key to log in with" "$k|another file"
	form_add kpath "key file" text "" "path of the private key (~ works)"
	form_add only "only this key" yn y "IdentitiesOnly: offer no other key"
	form_add jump ProxyJump text "" "bastion alias or user@host[:port]; empty = direct"
	form_add fwd "forward agent" yn n "the server may use your agent — trusted hosts only"
	form_add alive "keep-alive" yn y "ServerAliveInterval 60, ServerAliveCountMax 3"
	form_add more "more options" yn n "asks for lines such as LocalForward 8080 localhost:80"
	if ! form_run Continue host_check host_live; then
		term_close "new host cancelled"
		return
	fi
	[[ -n $hn ]] || hn=$alias
	port=$((10#$port))
	case $key in
	"ssh's defaults") ;;
	"another file")
		exp_home "$kpath"
		tilde_of "$EP"
		id=$TP
		[[ -f $EP ]] || printf '  %s(%s does not exist yet)%s\n' "$YE" "$EP" "$R"
		;;
	*)
		for ((i = 0; i < ${#K_NAME[@]}; i++)); do
			[[ ${K_NAME[$i]} == "$key" && -n ${K_PRIV[$i]} ]] && tilde_of "${K_PRIV[$i]}" && id=$TP
		done
		;;
	esac
	bl=("Host $alias" "    HostName $hn")
	[[ -n $user ]] && bl+=("    User $user")
	((port != 22)) && bl+=("    Port $port")
	if [[ -n $id ]]; then
		bl+=("    IdentityFile $id")
		[[ $only == y ]] && bl+=("    IdentitiesOnly yes")
	fi
	[[ -n $jump ]] && bl+=("    ProxyJump $jump")
	[[ $fwd == y ]] && bl+=("    ForwardAgent yes")
	[[ $alive == y ]] && bl+=("    ServerAliveInterval 60" "    ServerAliveCountMax 3")
	[[ $more == y ]] &&
		printf '  %sMore options as "Key value" (LocalForward 8080 localhost:80, Compression yes…), empty = done.%s\n' "$DI" "$R"
	while [[ $more == y ]]; do
		ask opt "  option       "
		[[ -z $opt ]] && break
		k=${opt%%[[:space:]=]*}
		if [[ ! $k =~ ^[A-Za-z]+$ || $k == "$opt" ]]; then
			printf '  %s"%s" is not "Key value" — skipped.%s\n' "$YE" "$opt" "$R"
			continue
		fi
		bl+=("    $opt")
	done
	printf '\n'
	for k in "${bl[@]}"; do printf '    %s%s%s\n' "$A" "$k" "$R"; done
	printf '\n'
	if ! confirm_yes "  Write it to $file? [y/N] "; then
		printf '  nothing written.\n'
		term_close "new host cancelled"
		return
	fi
	ensure_dir
	cfg_load "$file"
	if [[ -n $EOL ]]; then for ((i = 0; i < ${#bl[@]}; i++)); do bl[i]+=$EOL; done; fi
	at=$((${#CL[@]} + 1))
	for ((i = 1; i <= ${#CL[@]}; i++)); do
		kw_of "${CL[$((i - 1))]}"
		if [[ $KW == host && $KV == "*" ]]; then
			blk_range "$i"
			at=$BS
			break
		fi
	done
	if ((at > ${#CL[@]})); then
		((${#CL[@]})) && [[ -n ${CL[$((${#CL[@]} - 1))]%$'\r'} ]] && bl=("$EOL" "${bl[@]}")
		CL_NL=1
		cl_put "$at" "${bl[@]}"
	else
		cl_put "$at" "${bl[@]}" "$EOL"
	fi
	if cfg_save "$file"; then
		term_close "$alias added — T tests it, K copies a key there" "$GR"
	else
		term_close "$alias not added" "$RE"
	fi
}

edit_lines() { # file from to -> ED_OUT (lines after editing); 1 unchanged, 2 failed
	local tmp raw i ch=0
	local -a now=()
	tmp="${TMPDIR:-/tmp}/ssh-block.$$.conf"
	(umask 077 && : >"$tmp") || return 2
	for ((i = $2; i <= $3; i++)); do printf '%s\n' "${CL[$((i - 1))]}"; done >"$tmp"
	pick_editor
	# The editor may carry flags ("code --wait"), so it is split on spaces.
	# shellcheck disable=SC2086
	run_tty $ED "$tmp"
	while IFS= read -r raw || [[ -n $raw ]]; do now+=("$raw"); done <"$tmp"
	rm -f -- "$tmp"
	ED_OUT=(${now[@]+"${now[@]}"})
	if ((${#now[@]} != $3 - $2 + 1)); then ch=1; else
		for ((i = 0; i < ${#now[@]}; i++)); do
			[[ ${now[$i]} == "${CL[$(($2 - 1 + i))]}" ]] || ch=1
		done
	fi
	((ch)) && return 0
	return 1
}

host_edit() {
	local i=$GI f=${H_FILE[$GI]} L=${H_LINE[$GI]} a rc
	local -a keep=()
	if [[ ${H_KIND[$i]} == global ]]; then
		term_open "Edit — ${f##*/}"
		cfg_load "$f"
		keep=(${CL[@]+"${CL[@]}"})
		edit_lines "$f" 1 "${#CL[@]}"
		rc=$?
		if ((rc == 1)); then
			printf '\n  unchanged.\n'
			term_close "${f##*/} unchanged"
			return
		fi
		CL=(${ED_OUT[@]+"${ED_OUT[@]}"})
		CL_NL=1
		cfg_save "$f" && {
			term_close "${f##*/} saved" "$GR"
			return
		}
		term_close "not saved — ssh rejected it" "$RE"
		return
	fi
	term_open "Edit host — ${H_ALIAS[$i]}"
	block_check "$f" "$L" "${H_ALIAS[$i]}" || {
		term_close "config changed — press r" "$YE"
		return
	}
	blk_range "$L"
	keep=(${CL[@]+"${CL[@]}"})
	while :; do
		edit_lines "$f" "$L" "$BE"
		rc=$?
		if ((rc == 1)); then
			printf '\n  unchanged.\n'
			term_close "${H_ALIAS[$i]} unchanged"
			return
		fi
		((rc == 2)) && {
			term_close "could not open the editor" "$RE"
			return
		}
		local -a head=("${keep[@]:0:$((L - 1))}") tail=("${keep[@]:$BE}")
		CL=(${head[@]+"${head[@]}"} ${ED_OUT[@]+"${ED_OUT[@]}"} ${tail[@]+"${tail[@]}"})
		if cfg_save "$f"; then
			term_close "${H_ALIAS[$i]} saved" "$GR"
			return
		fi
		if GATE_READ=1 confirm_yes "  Discard your edit (No opens it again)? [y/N] "; then
			term_close "edit discarded — the config is unchanged" "$YE"
			return
		fi
		# Re-open the rejected text, not the original.
		CL=(${keep[@]+"${keep[@]}"})
		local -a mid=(${ED_OUT[@]+"${ED_OUT[@]}"})
		CL=(${head[@]+"${head[@]}"} ${mid[@]+"${mid[@]}"} ${tail[@]+"${tail[@]}"})
		BE=$((L - 1 + ${#mid[@]}))
		keep=(${CL[@]+"${CL[@]}"})
	done
}

host_dup() {
	local i=$GI f=${H_FILE[$GI]} L=${H_LINE[$GI]} new first ind j
	local -a bl=()
	if ((H_WILD[i])); then
		toast "C copies a host block, not a pattern" "$YE"
		return
	fi
	term_open "Copy host — ${H_ALIAS[$i]}"
	block_check "$f" "$L" "${H_ALIAS[$i]}" || {
		term_close "config changed — press r" "$YE"
		return
	}
	blk_range "$L"
	ask new "  new alias    " "${H_ALIAS[$i]%% *}-copy"
	alias_ok "$new" || {
		term_close "copy cancelled" "$YE"
		return
	}
	first=${CL[$((L - 1))]}
	ind=${first%%[![:space:]]*}
	kw_of "$first"
	bl=("${ind}Host ${new}${EOL}")
	for ((j = L + 1; j <= BE; j++)); do bl+=("${CL[$((j - 1))]}"); done
	cl_put $((BE + 1)) "$EOL" "${bl[@]}"
	printf '\n'
	if cfg_save "$f"; then
		term_close "$new added (a copy of ${H_ALIAS[$i]%% *}) — e edits it" "$GR"
	else
		term_close "copy not written" "$RE"
	fi
}

jump_lines() { # old new : in CL, hops through the alias old go through new -> JN lines, printed
	local j t key val e out hit ind
	local -a es=()
	JN=0
	for ((j = 1; j <= ${#CL[@]}; j++)); do
		trim_to t "${CL[$((j - 1))]%$'\r'}"
		key=${t%%[[:space:]=]*}
		case $key in [Pp][Rr][Oo][Xx][Yy][Jj][Uu][Mm][Pp]) ;; *) continue ;; esac
		val=${t#"$key"}
		val=${val#"${val%%[![:space:]]*}"}
		val=${val#=}
		IFS=, read -r -a es <<<"${val//\"/}"
		out="" hit=0
		for e in ${es[@]+"${es[@]}"}; do
			trim_to e "$e"
			hop_split "$e"
			[[ $HP_HOST == "$1" ]] && hit=1 e="$HP_PRE$2$HP_POST"
			out+="${out:+,}$e"
		done
		((hit)) || continue
		ind=${CL[$((j - 1))]%%[![:space:]]*}
		CL[j - 1]="${ind}${key} ${out}${EOL}"
		JN=$((JN + 1))
		trim_to val "$val"
		printf '    %s:%s  %s → %s\n' "${3##*/}" "$j" "$key $val" "$out"
	done
}

host_rename() {
	local i=$GI f=${H_FILE[$GI]} L=${H_LINE[$GI]} old=${H_ALIAS[$GI]%% *} new k t out first ind g
	local -a others=()
	if ((H_WILD[i])); then
		toast "n renames a host, not a pattern" "$YE"
		return
	fi
	term_open "Rename host — $old"
	block_check "$f" "$L" "${H_ALIAS[$i]}" || {
		term_close "config changed — press r" "$YE"
		return
	}
	ask new "  new alias    " "$old"
	[[ $new == "$old" ]] && {
		cancelled "rename cancelled"
		return
	}
	alias_ok "$new" || {
		term_close "rename cancelled" "$YE"
		return
	}
	first=${CL[$((L - 1))]}
	ind=${first%%[![:space:]]*}
	kw_of "$first"
	out=""
	for t in $KV; do
		if [[ $t == "$old" ]]; then out+="${out:+ }$new"; else out+="${out:+ }$t"; fi
	done
	printf '\n    %s:%s  Host %s → Host %s\n' "${f##*/}" "$L" "$KV" "$out"
	# ProxyJump lines that hop through the old alias follow it, in every config file.
	jump_lines "$old" "$new" "$f"
	g=$'\n'"$f"$'\n'
	for ((k = 0; k < ${#H_FILE[@]}; k++)); do
		[[ $g == *$'\n'"${H_FILE[$k]}"$'\n'* ]] && continue
		g+="${H_FILE[$k]}"$'\n'
		cfg_load "${H_FILE[$k]}"
		jump_lines "$old" "$new" "${H_FILE[$k]}"
		((JN)) && others+=("${H_FILE[$k]}")
	done
	printf '\n'
	if ! confirm_yes "  Write this? (a backup is kept) [y/N] "; then
		term_close "rename cancelled"
		return
	fi
	block_check "$f" "$L" "${H_ALIAS[$i]}" || {
		term_close "config changed — press r" "$YE"
		return
	}
	CL[L - 1]="${ind}Host ${out}${EOL}"
	jump_lines "$old" "$new" "$f" >/dev/null
	if ! cfg_save "$f"; then
		term_close "rename not written" "$RE"
		return
	fi
	t=""
	for f in ${others[@]+"${others[@]}"}; do
		cfg_load "$f"
		jump_lines "$old" "$new" "$f" >/dev/null
		((JN == 0)) || cfg_save "$f" || t=1
	done
	tun_rename_host "$old" "$new"
	for ((k = 0; k < ${#T_NAME[@]}; k++)); do
		[[ -n ${T_BOOT[$k]} && ${T_HOST[$k]} == "$old" ]] &&
			printf '  %sThe automatic start of %s still names %s: press A on it twice.%s\n' "$YE" "${T_NAME[$k]}" "$old" "$R"
	done
	[[ -n ${H_FTAGS[$i]} ]] && printf '  %shosts.conf (fleet tool) still lists %s: change it there.%s\n' "$YE" "$old" "$R"
	if [[ -n $t ]]; then
		term_close "$old renamed to $new, but a ProxyJump line still names $old" "$YE"
	else term_close "$old renamed to $new" "$GR"; fi
}

host_remove() {
	local i=$GI f=${H_FILE[$GI]} L=${H_LINE[$GI]} a hn port t
	if [[ ${H_KIND[$i]} == global ]]; then
		toast "these are the file's top options — e edits them" "$YE"
		return
	fi
	term_open "Remove host — ${H_ALIAS[$i]}"
	block_check "$f" "$L" "${H_ALIAS[$i]}" || {
		term_close "config changed — press r" "$YE"
		return
	}
	blk_range "$L"
	for ((a = BS; a <= BE; a++)); do printf '    %s%s%s\n' "$DI" "${CL[$((a - 1))]%$'\r'}" "$R"; done
	printf '\n'
	if ! confirm_yes "  Remove these lines from ${f##*/}? (a backup is kept) [y/N] "; then
		printf '  nothing removed.\n'
		term_close "remove cancelled"
		return
	fi
	# Drop one blank line too, so removing a block leaves no double gap.
	t=""
	((BE < ${#CL[@]})) && trim_to t "${CL[$BE]%$'\r'}"
	if ((BE < ${#CL[@]})) && [[ -z $t ]]; then cl_cut "$BS" $((BE + 1)); else cl_cut "$BS" "$BE"; fi
	cfg_save "$f" || {
		term_close "not removed" "$RE"
		return
	}
	hn=${H_HN[$i]:-${H_ALIAS[$i]%% *}}
	port=${H_PORT[$i]:-22}
	t=$hn
	((port != 22)) && t="[$hn]:$port"
	if [[ -r $KNOWN_FILE ]] && ssh-keygen -F "$t" -f "$KNOWN_FILE" >/dev/null 2>&1; then
		ask a "  Also forget its host key ($t) in known_hosts? [y/N] "
		[[ $a == [yY]* ]] && run_shown ssh-keygen -R "$t" -f "$KNOWN_FILE"
	fi
	term_close "${H_ALIAS[$i]%% *} removed" "$GR"
}

host_connect() {
	local i=$GI a=${H_ALIAS[$GI]%% *} rc
	term_open "ssh $a"
	printf '  %sexit or Ctrl-D ends the session and returns here.%s\n\n' "$DI" "$R"
	run_tty ssh_x "$a"
	rc=$?
	TERM_NOWAIT=1 # the session is over; run_tty already held an error
	if ((rc == 0)); then
		reach_set "$a" ok "connected and logged in"
		term_close "session to $a ended"
	else
		printf '\n  %sssh ended with code %s.%s\n' "$YE" "$rc" "$R"
		term_close "ssh $a ended with code $rc" "$YE"
	fi
}

show_host() { # index : the block as written and what ssh makes of it
	local i=$1 a=${H_ALIAS[$1]%% *} j
	printf '%s:%s\n\n' "${H_FILE[$i]}" "${H_LINE[$i]}"
	cfg_load "${H_FILE[$i]}"
	if [[ ${H_KIND[$i]} == global ]]; then
		blk_range 1
		for ((j = 1; j < H_LINE[i] + 0 || j <= H_END[i]; j++)); do printf '  %s\n' "${CL[$((j - 1))]%$'\r'}"; done
	else
		blk_range "${H_LINE[$i]}"
		for ((j = BS; j <= BE; j++)); do printf '  %s\n' "${CL[$((j - 1))]%$'\r'}"; done
	fi
	if ((H_WILD[i] == 0)); then
		printf '\nEffective settings (ssh -G %s), as ssh will connect:\n\n' "$a"
		ssh_x -G "$a" 2>&1 | sed 's/^/  /'
	fi
}

host_copyid() {
	local i=$GI a=${H_ALIAS[$GI]%% *} id pub="" k n
	if ((H_WILD[i])); then
		toast "K copies a key to a host, not to a pattern" "$YE"
		return
	fi
	term_open "Copy a key to $a"
	for id in ${H_ID[$i]}; do
		exp_home "$id"
		[[ -f $EP.pub ]] && pub=$EP.pub && break
	done
	if [[ -z $pub ]]; then
		printf '  Which key should %s accept?\n' "$a"
		pick_key "  key          (number or path) " 1 || {
			cancelled "copy cancelled"
			return
		}
		pub=$PK.pub
		[[ $PK == *.pub ]] && pub=$PK
	fi
	if [[ ! -f $pub ]]; then
		printf '\n  %s%s does not exist.%s\n' "$YE" "$pub" "$R"
		term_close "no public key" "$YE"
		return
	fi
	printf '  %sAppends %s to ~/.ssh/authorized_keys on %s (once — an existing line is kept).%s\n' "$DI" "${pub##*/}" "$a" "$R"
	printf '  %sssh may ask for the password one last time.%s\n\n' "$DI" "$R"
	if ((${#SSH_F[@]} == 0)) && command -v ssh-copy-id >/dev/null 2>&1; then
		run_shown ssh-copy-id -i "$pub" "$a"
	else
		# The portable path (no ssh-copy-id, or a non-default config).
		run_shown ssh_x "$a" "sh -c 'umask 077; mkdir -p ~/.ssh; k=\$(cat); grep -qxF \"\$k\" ~/.ssh/authorized_keys 2>/dev/null || printf \"%s\\n\" \"\$k\" >> ~/.ssh/authorized_keys'" <"$pub"
	fi
	if ((RC == 0)); then
		term_close "key copied to $a — T tests the login" "$GR"
	else
		term_close "copy to $a failed" "$RE"
	fi
}

# --- Keys ------------------------------------------------------------------------
key_check() { # form check of key_new; fills in an empty file name
	local def n=2
	if [[ -z $name ]]; then
		case $t in ed25519-sk) def=id_ed25519_sk ;; ecdsa*) def=id_ecdsa ;; rsa*) def=id_rsa ;; *) def=id_ed25519 ;; esac
		name=$def
		while [[ -e $SSH_DIR/$name || -e $SSH_DIR/$name.pub ]]; do
			name="${def}_$n"
			n=$((n + 1))
		done
	fi
	file_ok "$name" || {
		form_bad name "\"$name\" is not a plain file name"
		return 1
	}
	[[ ! -e $SSH_DIR/$name && ! -e $SSH_DIR/$name.pub ]] || {
		form_bad name "$name exists — it is never overwritten"
		return 1
	}
	[[ $rounds =~ ^[1-9][0-9]{0,3}$ ]] || {
		form_bad rounds "a number from 1 to 9999"
		return 1
	}
}

key_new() {
	local t name cm rounds a file
	local -a args=()
	term_open "New key"
	form_new
	form_add t type pick "" "ed25519 fits nearly always; -sk needs a FIDO2 key; rsa for very old servers" "ed25519|ed25519-sk|ecdsa 521|rsa 4096"
	form_add name "file name" text "" "in $SSH_DIR; empty = the usual name for the type"
	form_add cm comment text "${USER:-${USERNAME:-me}}@${HOSTNAME:-host}"
	form_add rounds "KDF rounds" text 100 "how hard the passphrase is to brute-force"
	if ! form_run "Create" key_check; then
		term_close "new key cancelled"
		return
	fi
	case $t in
	ed25519-sk) args=(-t ed25519-sk) ;;
	ecdsa*) args=(-t ecdsa -b 521) ;;
	rsa*) args=(-t rsa -b 4096) ;;
	*) args=(-t ed25519) ;;
	esac
	file="$SSH_DIR/$name"
	args+=(-a "$rounds" -C "$cm" -f "$file")
	printf '\n  %sssh-keygen asks for a passphrase next. Empty = none; a passphrase plus the agent is safer.%s\n\n' "$DI" "$R"
	ensure_dir
	if ! run_shown ssh-keygen "${args[@]}"; then
		term_close "key not created" "$RE"
		return
	fi
	if [[ $AGENT == on || $AGENT == empty ]]; then
		ask a "  Load it into the agent now? [y/N] "
		[[ $a == [yY]* ]] && run_shown ssh-add "$file"
	fi
	term_close "$name created — K on a host copies it there" "$GR"
}

key_view() { # index
	local i=$1 p=${K_PUB[$1]:-${K_PRIV[$1]}}
	printf '%s\n\n' "${K_PUB[$i]:-${K_PRIV[$i]}}"
	[[ -n ${K_PUB[$i]} ]] && {
		printf 'Public key (paste into authorized_keys or a Git host):\n\n'
		cat -- "${K_PUB[$i]}"
		printf '\n'
	}
	printf 'Fingerprints:\n'
	ssh-keygen -l -f "$p" 2>&1 | sed 's/^/  /'
	ssh-keygen -l -E md5 -f "$p" 2>&1 | sed 's/^/  /'
	if [[ $p == *-cert.pub ]]; then
		printf '\nCertificate:\n'
		ssh-keygen -L -f "$p" 2>&1 | sed 's/^/  /'
		return 0
	fi
	printf '\nRandom art:\n'
	ssh-keygen -lv -f "$p" 2>&1 | sed '1d; s/^/  /'
	[[ -n ${K_USED[$i]} ]] && printf '\nUsed by: %s\n' "${K_USED[$i]}"
}

key_makepub() {
	local i=$GI p=${K_PRIV[$GI]}
	term_open "Rebuild public key — ${K_NAME[$i]}"
	printf '  %s$ ssh-keygen -y -f %s > %s.pub%s\n\n' "$DI" "$p" "$p" "$R"
	gate "write $p.pub" || {
		term_close
		return
	}
	if ssh-keygen -y -f "$p" >"$p.pub.tmp"; then
		mv -f -- "$p.pub.tmp" "$p.pub"
		chmod 644 "$p.pub" 2>/dev/null
		term_close "${K_NAME[$i]}.pub written" "$GR"
	else
		rm -f -- "$p.pub.tmp"
		term_close "could not read the key" "$RE"
	fi
}

key_passphrase() {
	local i=$GI
	[[ -n ${K_PRIV[$i]} ]] || {
		toast "P needs the private key; this is only a public key" "$YE"
		return
	}
	term_open "Passphrase — ${K_NAME[$i]}"
	printf '  %sEnter the old passphrase (if any), then the new one. Empty new = remove it.%s\n\n' "$DI" "$R"
	if run_shown ssh-keygen -p -f "${K_PRIV[$i]}"; then
		term_close "passphrase of ${K_NAME[$i]} changed" "$GR"
	else
		term_close "passphrase unchanged" "$YE"
	fi
}

key_comment() {
	local i=$GI cm a line k
	term_open "Comment — ${K_NAME[$i]}"
	ask cm "  new comment  " "${K_CMT[$i]}"
	[[ $cm == "${K_CMT[$i]}" ]] && {
		cancelled "comment unchanged"
		return
	}
	gate "set the comment of ${K_NAME[$i]} to $cm" || {
		term_close
		return
	}
	if [[ -n ${K_PRIV[$i]} ]]; then
		if run_shown ssh-keygen -c -C "$cm" -f "${K_PRIV[$i]}"; then
			# Older ssh-keygen leaves the .pub alone: rewrite its comment too.
			if [[ -n ${K_PUB[$i]} ]] && IFS=' ' read -r k a _ <"${K_PUB[$i]}"; then
				printf '%s %s %s\n' "$k" "$a" "$cm" >"${K_PUB[$i]}"
			fi
			term_close "comment set" "$GR"
		else
			term_close "comment unchanged" "$RE"
		fi
		return
	fi
	IFS=' ' read -r k a _ <"${K_PUB[$i]}" && printf '%s %s %s\n' "$k" "$a" "$cm" >"${K_PUB[$i]}"
	term_close "comment set" "$GR"
}

refs_update() { # old-path new-path : IdentityFile lines in every config file follow
	local old=$1 new=$2 f j t key val n=0 ind done_files=" "
	local i
	for ((i = 0; i < ${#H_FILE[@]}; i++)); do
		f=${H_FILE[$i]}
		[[ $done_files == *" $f "* ]] && continue
		done_files+="$f "
		cfg_load "$f"
		n=0
		for ((j = 1; j <= ${#CL[@]}; j++)); do
			trim_to t "${CL[$((j - 1))]%$'\r'}"
			key=${t%%[[:space:]=]*}
			case $key in [Ii][Dd][Ee][Nn][Tt][Ii][Tt][Yy][Ff][Ii][Ll][Ee]) ;; *) continue ;; esac
			val=${t#"$key"}
			val=${val#"${val%%[![:space:]]*}"}
			val=${val#=}
			trim_to val "${val//\"/}"
			exp_home "$val"
			[[ $EP == "$old" ]] || continue
			tilde_of "$new"
			ind=${CL[$((j - 1))]%%[![:space:]]*}
			CL[j - 1]="${ind}${key} ${TP}${EOL}"
			n=$((n + 1))
		done
		if ((n)); then
			printf '  %s%s IdentityFile line(s) in %s%s\n' "$DI" "$n" "${f##*/}" "$R"
			cfg_save "$f"
		fi
	done
}

key_rename() {
	local i=$GI new old a base
	term_open "Rename key — ${K_NAME[$i]}"
	ask new "  new name     " "${K_NAME[$i]%.pub}"
	if ! file_ok "$new" || [[ $new == "${K_NAME[$i]%.pub}" ]]; then
		cancelled "rename cancelled"
		return
	fi
	if [[ -e $SSH_DIR/$new || -e $SSH_DIR/$new.pub ]]; then
		printf '\n  %s%s exists.%s\n' "$YE" "$new" "$R"
		term_close "$new exists" "$YE"
		return
	fi
	printf '\n'
	if [[ -n ${K_PRIV[$i]} ]]; then
		run_shown mv -- "${K_PRIV[$i]}" "$SSH_DIR/$new" || {
			term_close "rename failed" "$RE"
			return
		}
	fi
	[[ -n ${K_PUB[$i]} ]] && run_shown mv -- "${K_PUB[$i]}" "$SSH_DIR/$new.pub"
	if [[ -n ${K_USED[$i]} && -n ${K_PRIV[$i]} ]]; then
		ask a "  Point the hosts that use it (${K_USED[$i]}) at the new name? [Y/n] "
		[[ $a == [nN]* ]] || refs_update "${K_PRIV[$i]}" "$SSH_DIR/$new"
	fi
	term_close "${K_NAME[$i]} renamed to $new" "$GR"
}

key_trash() {
	local i=$GI d f a
	term_open "Remove key — ${K_NAME[$i]}"
	for f in "${K_PRIV[$i]}" "${K_PUB[$i]}"; do [[ -n $f ]] && printf '    %s\n' "$f"; done
	[[ -n ${K_USED[$i]} ]] && printf '\n  %sUsed by: %s — those hosts will stop logging in with it.%s\n' "$YE" "${K_USED[$i]}" "$R"
	printf '\n  %sMoved to %s/.trash-<time>/, not deleted: move it back to undo.%s\n\n' "$DI" "$SSH_DIR" "$R"
	if ! { confirm_yes "  Remove ${K_NAME[$i]}? [y/N] " && gate "move ${K_NAME[$i]} to the trash folder"; }; then
		printf '  nothing removed.\n'
		term_close "remove cancelled"
		return
	fi
	if ((K_LOADED[i])) && [[ -n ${K_PUB[$i]} ]]; then
		run_shown ssh-add -d "${K_PUB[$i]}"
	fi
	stamp
	d="$SSH_DIR/.trash-$STAMP"
	(umask 077 && mkdir -p -- "$d") || {
		term_close "cannot create $d" "$RE"
		return
	}
	for f in "${K_PRIV[$i]}" "${K_PUB[$i]}"; do
		[[ -n $f ]] && run_shown mv -- "$f" "$d/"
	done
	term_close "${K_NAME[$i]} moved to ${d##*/}" "$GR"
}

fix_perms() {
	local i f a n=0
	local -a priv=() pubs=()
	term_open "Fix permissions — ${SSH_DIR}"
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		[[ -n ${K_PRIV[$i]} ]] && priv+=("${K_PRIV[$i]}")
		[[ -n ${K_PUB[$i]} ]] && pubs+=("${K_PUB[$i]}")
	done
	for f in "$SSH_CFG" "$SSH_DIR/authorized_keys"; do [[ -f $f ]] && priv+=("$f"); done
	[[ -f $KNOWN_FILE ]] && pubs+=("$KNOWN_FILE")
	printf '  700  %s\n' "$SSH_DIR"
	for f in ${priv[@]+"${priv[@]}"}; do printf '  600  %s\n' "${f##*/}"; done
	for f in ${pubs[@]+"${pubs[@]}"}; do printf '  644  %s\n' "${f##*/}"; done
	printf '\n'
	if ! { confirm_yes "  Apply? [y/N] " && gate "chmod 700 $SSH_DIR, 600 and 644 on its files"; }; then
		printf '  nothing changed.\n'
		term_close "permissions unchanged"
		return
	fi
	chmod 700 "$SSH_DIR" && n=$((n + 1))
	for f in ${priv[@]+"${priv[@]}"}; do chmod 600 "$f" && n=$((n + 1)); done
	for f in ${pubs[@]+"${pubs[@]}"}; do chmod 644 "$f" && n=$((n + 1)); done
	printf '  %s%s file(s) set%s\n' "$GR" "$n" "$R"
	if on_win && command -v icacls >/dev/null 2>&1; then
		printf '\n  %sThe Windows OpenSSH client (ssh.exe in System32) checks NTFS rights instead:%s\n' "$DI" "$R"
		printf '  %sremoving inherited rights leaves only %s on the private files.%s\n' "$DI" "${USERNAME:-you}" "$R"
		ask a "  Lock the private files down with icacls too? [y/N] "
		if [[ $a == [yY]* ]]; then
			for f in ${priv[@]+"${priv[@]}"}; do
				run_shown win_lock "$f"
			done
		fi
	fi
	term_close "permissions fixed" "$GR"
}

win_lock() { # file : only the current Windows user keeps access
	MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' icacls "$(cygpath -w "$1")" /inheritance:r /grant:r "${USERNAME}:F"
}

# --- Agent -----------------------------------------------------------------------
agent_start() { # this session's agent; also written to ~/.ssh/agent.env
	local out line sock="" pid=""
	gate "start ssh-agent and write $SSH_DIR/agent.env" || return 1
	busy_note "starting ssh-agent…" # ssh-agent, mkdir, chmod, umask: ~4 forks
	out=$(ssh-agent -s 2>&1) || {
		toast "ssh-agent failed: ${out%%$'\n'*}" "$RE"
		return 1
	}
	while IFS= read -r line; do
		case $line in
		SSH_AUTH_SOCK=*) sock=${line#SSH_AUTH_SOCK=} ;;
		SSH_AGENT_PID=*) pid=${line#SSH_AGENT_PID=} ;;
		esac
	done <<<"$out"
	sock=${sock%%;*}
	pid=${pid%%;*}
	[[ -n $sock ]] || {
		toast "ssh-agent printed no socket" "$RE"
		return 1
	}
	export SSH_AUTH_SOCK=$sock SSH_AGENT_PID=$pid
	ensure_dir
	(umask 077 && printf 'SSH_AUTH_SOCK=%s; export SSH_AUTH_SOCK;\nSSH_AGENT_PID=%s; export SSH_AGENT_PID;\n' "$sock" "$pid" >"$SSH_DIR/agent.env")
	toast "agent started (pid $pid) — ~/.ssh/agent.env lets your shells reuse it" "$GR"
	start_scan
}

agent_toggle() {
	local i=$GI k=${G_KEY[$GI]} f life a
	local -a args=()
	if [[ $AGENT == none ]]; then
		agent_start
		return
	fi
	if ((G_ON[i])); then
		if ((k < 0)); then
			toast "this key was added from elsewhere — c clears all" "$YE"
			return
		fi
		f=${K_PUB[$k]:-${K_PRIV[$k]}}
		quick "removing ${G_NAME[$i]}…" "${G_NAME[$i]} removed from the agent" ssh-add -d "$f"
		return
	fi
	term_open "Add to agent — ${G_NAME[$i]}"
	ask life "  keep it for  (e.g. 30m, 8h; empty = until the agent stops) "
	[[ -n $life ]] && args+=(-t "$life")
	if [[ $(uname -s 2>/dev/null) == Darwin ]]; then
		ask a "  Remember the passphrase in the macOS keychain? [y/N] "
		[[ $a == [yY]* ]] && args+=(--apple-use-keychain)
	fi
	printf '\n'
	if run_shown ssh-add ${args[@]+"${args[@]}"} "${K_PRIV[$k]}"; then
		term_close "${G_NAME[$i]} added to the agent" "$GR"
	else
		term_close "not added" "$RE"
	fi
}

agent_addall() {
	local i life
	local -a files=() args=()
	if [[ $AGENT == none ]]; then
		agent_start
		return
	fi
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		[[ -n ${K_PRIV[$i]} ]] && ((! K_LOADED[i])) && files+=("${K_PRIV[$i]}")
	done
	((${#files[@]})) || {
		toast "every key is already in the agent" "$GR"
		return
	}
	term_open "Add all keys to the agent"
	ask life "  keep them for (e.g. 8h; empty = until the agent stops) "
	[[ -n $life ]] && args+=(-t "$life")
	printf '\n'
	if run_shown ssh-add ${args[@]+"${args[@]}"} "${files[@]}"; then
		term_close "${#files[@]} key(s) added" "$GR"
	else
		term_close "some keys were not added" "$YE"
	fi
}

agent_clear() {
	if [[ $AGENT == none ]]; then
		toast "no agent running" "$YE"
		return
	fi
	term_open "Clear the agent"
	if confirm_yes "  Remove all ${#A_FP[@]} identities from the agent? [y/N] "; then
		run_shown ssh-add -D
		term_close "agent cleared" "$GR"
	else
		term_close "agent unchanged"
	fi
}

AS_BEGIN="# >>> cli-toolbox ssh-agent >>>"
AS_END="# <<< cli-toolbox ssh-agent <<<"
profile_file() { # -> PF, the shell profile the autostart block goes to
	case ${SHELL:-} in
	*zsh) PF="$HOME/.zshrc" ;;
	*) PF="$HOME/.bashrc" ;;
	esac
}

agent_autostart() {
	local a line inblk=0 has=0 t
	local -a out=()
	profile_file
	term_open "Agent autostart"
	if [[ -r $PF ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			[[ ${line%$'\r'} == "$AS_BEGIN" ]] && has=1
		done <"$PF"
	fi
	printf '    %s1)%s %s the autostart block in %s\n' "$B" "$R" "$( ((has)) && echo Remove || echo Add)" "$PF"
	printf '       %sone agent per login, reused by every shell (via ~/.ssh/agent.env)%s\n' "$DI" "$R"
	printf '    %s2)%s AddKeysToAgent yes in the config %s(a key loads on its first use)%s\n\n' "$B" "$R" "$DI" "$R"
	ask t "  choice       " 1
	case $t in
	2)
		cfg_load "$SSH_CFG"
		for ((a = 1; a <= ${#CL[@]}; a++)); do
			case ${CL[$((a - 1))]} in *[Aa][Dd][Dd][Kk][Ee][Yy][Ss][Tt][Oo][Aa][Gg][Ee][Nn][Tt]*)
				printf '\n  %sThe config already sets AddKeysToAgent (line %s).%s\n' "$YE" "$a" "$R"
				term_close "AddKeysToAgent already set" "$YE"
				return
				;;
			esac
		done
		ensure_dir
		cl_put 1 "# Load a key into the agent the first time it is used (toolbox ssh).${EOL}" "AddKeysToAgent yes${EOL}" "$EOL"
		cfg_save "$SSH_CFG" && term_close "AddKeysToAgent yes added" "$GR" || term_close "config not changed" "$RE"
		return
		;;
	esac
	gate "change the autostart block in $PF" || {
		term_close
		return
	}
	if ((has)); then
		while IFS= read -r line || [[ -n $line ]]; do
			[[ ${line%$'\r'} == "$AS_BEGIN" ]] && inblk=1
			((inblk)) || out+=("$line")
			[[ ${line%$'\r'} == "$AS_END" ]] && inblk=0
		done <"$PF"
		cp -p -- "$PF" "$PF.bak-cli-toolbox" 2>/dev/null
		printf '%s\n' ${out[@]+"${out[@]}"} >"$PF"
		term_close "autostart removed from ${PF##*/}" "$GR"
		return
	fi
	{
		printf '\n%s\n' "$AS_BEGIN"
		printf '%s\n' '# One ssh-agent per login, shared by every shell (added by toolbox ssh).' \
			'if [ -f "$HOME/.ssh/agent.env" ]; then . "$HOME/.ssh/agent.env" >/dev/null; fi' \
			'if ! kill -0 "${SSH_AGENT_PID:-0}" 2>/dev/null; then' \
			'    (umask 077; ssh-agent -s | grep -v "^echo" >"$HOME/.ssh/agent.env")' \
			'    . "$HOME/.ssh/agent.env" >/dev/null' \
			'fi'
		printf '%s\n' "$AS_END"
	} >>"$PF"
	printf '  %swritten to %s — new shells start or reuse the agent.%s\n' "$GR" "$PF" "$R"
	term_close "autostart added to ${PF##*/}" "$GR"
}

# --- Known hosts -------------------------------------------------------------------
known_add() {
	local hp h port a tmp n=0 hashed=0 line
	term_open "Add a host key"
	printf '  %sFetches the keys the server offers (ssh-keyscan) and shows their fingerprints.%s\n' "$DI" "$R"
	printf '  %sCompare them with what the server admin gives you before trusting them.%s\n\n' "$DI" "$R"
	ask hp "  host[:port]  "
	[[ -z $hp ]] && {
		cancelled "nothing added"
		return
	}
	h=${hp%:*}
	port=22
	[[ $hp == *:* ]] && port=${hp##*:}
	[[ $port =~ ^[0-9]+$ ]] || port=22
	tmp="${TMPDIR:-/tmp}/ssh-keyscan.$$"
	printf '\n'
	# Only the keys go to the file (run_shown would add its own lines to it).
	printf '  %s$ ssh-keyscan -T 6 -p %s %s%s\n\n' "$DI" "$port" "$h" "$R"
	ssh-keyscan -T 6 -p "$port" "$h" >"$tmp.raw" 2>/dev/null
	# Newer ssh-keyscan prints "# host SSH-2.0-…" banners on stdout: keys only.
	: >"$tmp"
	while IFS= read -r line; do
		line=${line%$'\r'}
		[[ -n $line && $line != \#* ]] || continue
		printf '%s\n' "$line" >>"$tmp"
		n=$((n + 1))
	done <"$tmp.raw"
	rm -f -- "$tmp.raw"
	if ((n == 0)); then
		rm -f -- "$tmp"
		printf '  %sNo keys came back (host down, or no SSH on port %s).%s\n' "$YE" "$port" "$R"
		term_close "no host keys from $hp" "$YE"
		return
	fi
	printf '  Fingerprints:\n'
	ssh-keygen -l -f "$tmp" 2>&1 | sed 's/^/    /'
	if [[ -r $KNOWN_FILE ]]; then
		while IFS= read -r line; do [[ $line == "|1|"* ]] && hashed=1 && break; done <"$KNOWN_FILE"
	fi
	printf '\n'
	if ! { confirm_yes "  Trust these $n key(s) for $hp? [y/N] " && gate "add $n key(s) for $hp to $KNOWN_FILE"; }; then
		rm -f -- "$tmp"
		printf '  nothing added.\n'
		term_close "host key not added"
		return
	fi
	if ((hashed)); then
		ask a "  Your known_hosts is hashed — hash these too? [Y/n] "
		[[ $a == [nN]* ]] || ssh-keygen -H -f "$tmp" >/dev/null 2>&1
		rm -f -- "$tmp.old"
	fi
	ensure_dir
	cat -- "$tmp" >>"$KNOWN_FILE" && chmod 644 "$KNOWN_FILE" 2>/dev/null
	rm -f -- "$tmp"
	term_close "$n key(s) for $hp added" "$GR"
}

known_remove() {
	local i=$GI n=${N_LINE[$GI]} j=0 line a
	local -a out=()
	term_open "Remove a known host line"
	known_label "$i"
	printf '  line %s: %s %s\n\n' "$n" "$NL" "${N_TYPE[$i]}"
	if ! { confirm_yes "  Remove it? (known_hosts.old keeps the previous file) [y/N] " && gate "remove line $n from $KNOWN_FILE"; }; then
		printf '  nothing removed.\n'
		term_close "remove cancelled"
		return
	fi
	while IFS= read -r line || [[ -n $line ]]; do
		j=$((j + 1))
		((j == n)) && continue
		out+=("$line")
	done <"$KNOWN_FILE"
	cp -p -- "$KNOWN_FILE" "$KNOWN_FILE.old"
	printf '%s\n' ${out[@]+"${out[@]}"} >"$KNOWN_FILE"
	((${#out[@]})) || : >"$KNOWN_FILE"
	term_close "line $n removed from known_hosts" "$GR"
}

known_hash() {
	term_open "Hash known_hosts"
	printf '  %sHashing hides the host names in the file (if it is stolen, it does not list your servers).%s\n' "$DI" "$R"
	printf '  %sssh still finds them; this list then shows [hashed]. The old file stays as known_hosts.old.%s\n\n' "$DI" "$R"
	if confirm_yes "  Hash every line now? [y/N] "; then
		run_shown ssh-keygen -H -f "$KNOWN_FILE"
		term_close "known_hosts hashed" "$GR"
	else
		term_close "known_hosts unchanged"
	fi
}

known_view() { # index
	local i=$1 tmp line j=0
	tmp="${TMPDIR:-/tmp}/ssh-known.$$"
	while IFS= read -r line || [[ -n $line ]]; do
		j=$((j + 1))
		((j == N_LINE[i])) && printf '%s\n' "$line" >"$tmp" && break
	done <"$KNOWN_FILE"
	printf 'known_hosts line %s\n\n' "${N_LINE[$i]}"
	cut -c1-200 "$tmp"
	printf '\nFingerprint:\n  '
	ssh-keygen -l -f "$tmp" 2>&1
	rm -f -- "$tmp"
}

# --- Tunnels ------------------------------------------------------------------------
port_busy() { # port : 0 when something listens on 127.0.0.1:port
	(exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null
}

tun_rename_host() { # old new : saved tunnels through the old alias follow it
	local n k s h
	local -a out=()
	[[ -r $TUN_FILE ]] || return 0
	gate "update $TUN_FILE" || return 1
	while IFS='|' read -r n k s h; do
		h=${h%$'\r'}
		[[ $h == "$1" ]] && h=$2
		out+=("$n|$k|$s|$h")
	done <"$TUN_FILE"
	printf '%s\n' ${out[@]+"${out[@]}"} >"$TUN_FILE"
}

tun_live() { # form hook: the ends this kind has
	local f
	for f in pl rh rp bind pr lh lp pd; do form_off "$f" 1; done
	FORM_NOTES=()
	case $k in
	local)
		for f in pl rh rp bind; do form_off "$f" 0; done
		form_note "A port here reaches a port behind the server (a database on the server)."
		[[ $bind == 0.0.0.0 ]] && form_note "0.0.0.0: anyone on your network can use this tunnel."
		;;
	remote)
		for f in pr lh lp; do form_off "$f" 0; done
		form_note "A port on the server reaches a port here (show the server your dev app)."
		;;
	*)
		form_off pd 0
		form_note "A proxy here; traffic leaves from the server (browse as the server)."
		;;
	esac
}

tun_check() { # form check -> p spec name
	local v n2 _r
	[[ -n $host && $host != -* && $host != *[[:space:]]* ]] || {
		form_bad host "an alias or user@host"
		return 1
	}
	case $k in
	local) set -- pl rp ;;
	remote) set -- pr lp ;;
	*) set -- pd ;;
	esac
	for v in "$@"; do
		[[ ${!v} =~ ^[0-9]{1,5}$ ]] && ((10#${!v} >= 1 && 10#${!v} <= 65535)) || {
			form_bad "$v" "\"${!v}\" is not a port"
			return 1
		}
	done
	p=${!1}
	case $k in
	local) spec="${bind:-127.0.0.1}:$p:${rh:-localhost}:$rp" ;;
	remote) spec="$p:${lh:-localhost}:$lp" ;;
	*) spec="127.0.0.1:$p" ;;
	esac
	for v in host rh lh bind; do
		[[ ${!v} != *"|"* ]] || {
			form_bad "$v" "no | allowed here"
			return 1
		}
	done
	name=${tname:-${host##*@}-$p}
	name=${name//[^A-Za-z0-9._-]/-}
	[[ -r $TUN_FILE ]] || return 0
	while IFS='|' read -r n2 _r; do
		[[ $n2 == "$name" ]] && {
			form_bad tname "a tunnel named $name exists"
			return 1
		}
	done <"$TUN_FILE"
	return 0
}

tun_new() {
	local k host tname name="" spec="" p="" pl rh rp bind pr lh lp pd a def="" i
	for ((i = 0; i < ${#H_ALIAS[@]}; i++)); do ((H_WILD[i])) || {
		def=${H_ALIAS[$i]%% *}
		break
	}; done
	term_open "New tunnel"
	form_new
	form_add k kind pick local "" "local|remote|SOCKS proxy"
	form_add host "through host" text "$def" "an alias, or user@host"
	form_add pl "local port" text 8080
	form_add rh "to host" text localhost "as the server sees it"
	form_add rp "to port" text 80
	form_add bind "listen on" text 127.0.0.1 "127.0.0.1 = this PC only, 0.0.0.0 = your network"
	form_add pr "server port" text 8080 "opened on the server"
	form_add lh "to host" text localhost "as this PC sees it"
	form_add lp "to port" text 3000
	form_add pd "SOCKS port" text 1080
	form_add tname name text "" "empty = from the host and the port"
	form_run Save tun_check tun_live || {
		term_close "new tunnel cancelled"
		return
	}
	case $k in remote) k=R ;; local) k=L ;; *) k=D ;; esac
	[[ $k != R ]] && port_busy "$p" && printf '  %sport %s is in use here — it will fail until that is freed.%s\n' "$YE" "$p" "$R"
	gate "save tunnel $name in $TUN_FILE" || {
		term_close
		return
	}
	printf '%s|%s|%s|%s\n' "$name" "$k" "$spec" "$host" >>"$TUN_FILE"
	printf '  %s%s saved to %s%s\n' "$DI" "$name" "$TUN_FILE" "$R"
	ask a "  Start it now? [Y/n] "
	if [[ $a == [nN]* ]]; then
		term_close "$name saved (stopped) — Enter starts it" "$GR"
		return
	fi
	tun_up "$name" "$k" "$spec" "$host"
}

tun_up() { # name kind spec host : start in the open terminal (may prompt)
	local name=$1 k=$2 spec=$3 host=$4 out pid
	local -a args=(-f -N -M -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o ServerAliveCountMax=3)
	if ! tun_dir_make; then
		term_close "tunnel $name not started" "$RE"
		return
	fi
	tun_pidfile "$name"
	[[ -n $GATE ]] || rm -f -- "$TCS" "$TPF"
	args+=(-S "$TCS")
	case $k in L) args+=(-L "$spec") ;; R) args+=(-R "$spec") ;; D) args+=(-D "$spec") ;; esac
	printf '\n'
	if ! run_shown ssh_x "${args[@]}" "$host" || [[ -n $GATE ]]; then
		term_close "tunnel $name did not start" "$RE"
		return
	fi
	out=$(ssh_x -S "$TCS" -O check "$host" 2>&1)
	pid=${out#*pid=}
	pid=${pid%%)*}
	if [[ $pid =~ ^[0-9]+$ ]]; then
		printf '%s %s\n' "$pid" "$(date '+%Y-%m-%d %H:%M')" >"$TPF"
		term_close "tunnel $name up (pid $pid)" "$GR"
	else
		printf '  %s%s%s\n' "$YE" "$out" "$R"
		term_close "tunnel $name started, but its control socket did not answer" "$YE"
	fi
}

tun_down() { # name host : stop it (background-safe: no prompts)
	local pid=""
	tun_dir_ok || {
		echo "$TUN_DIR is missing or not yours"
		return 1
	}
	tun_pidfile "$1"
	[[ -r $TPF ]] && read -r pid _ <"$TPF"
	ssh_x -S "$TCS" -O exit "$2" 2>/dev/null || { [[ $pid =~ ^[0-9]+$ ]] && kill "$pid" 2>/dev/null; }
	rm -f -- "$TPF" "$TCS"
	return 0
}

tun_toggle() {
	local i=$GI
	if [[ -n ${T_BOOT[$i]} ]]; then
		if [[ ${T_ALIVE[$i]} == alive ]]; then
			boot_ctl stop "${T_NAME[$i]}" && quick "stopping ${T_NAME[$i]}…" "${T_NAME[$i]} stopped until the next login or boot" "${BC[@]}"
		else boot_ctl start "${T_NAME[$i]}" && quick "starting ${T_NAME[$i]}…" "${T_NAME[$i]} started" "${BC[@]}"; fi
		return
	fi
	if [[ ${T_ALIVE[$i]} == alive ]]; then
		quick "stopping ${T_NAME[$i]}…" "${T_NAME[$i]} stopped" tun_down "${T_NAME[$i]}" "${T_HOST[$i]}"
		return
	fi
	term_open "Start tunnel — ${T_NAME[$i]}"
	tun_up "${T_NAME[$i]}" "${T_KIND[$i]}" "${T_SPEC[$i]}" "${T_HOST[$i]}"
}

tun_test() {
	local i=$GI p s=${T_SPEC[$GI]}
	if [[ ${T_ALIVE[$i]} != alive ]]; then
		toast "${T_NAME[$i]} is stopped — Enter starts it" "$YE"
		return
	fi
	case ${T_KIND[$i]} in
	L | D)
		p=${s#*:}
		[[ ${T_KIND[$i]} == L ]] && p=${p%%:*}
		[[ $s == *:*:*:* ]] || p=${s%%:*}
		[[ ${T_KIND[$i]} == D ]] && p=${s##*:}
		if port_busy "$p"; then toast "✔ 127.0.0.1:$p accepts connections" "$GR"; else toast "✖ nothing answers on 127.0.0.1:$p" "$RE"; fi
		;;
	*)
		toast "✔ ${T_NAME[$i]}: ssh pid ${T_PID[$i]} alive (the remote end is on the server)" "$GR"
		;;
	esac
}

tun_remove() {
	local i=$GI n k s h
	local -a out=()
	if [[ ${T_SRC[$i]} == config ]]; then
		if [[ ${T_ALIVE[$i]} == alive ]]; then
			quick "stopping ${T_NAME[$i]}…" "${T_NAME[$i]} stopped (its forwards stay in the config)" tun_down "${T_NAME[$i]}" "${T_HOST[$i]}"
		else
			toast "these forwards live in the config — e on the host edits them" "$YE"
		fi
		return
	fi
	term_open "Remove tunnel — ${T_NAME[$i]}"
	if ! { confirm_yes "  Stop and forget ${T_NAME[$i]}? [y/N] " && gate "stop and remove tunnel ${T_NAME[$i]}"; }; then
		term_close "tunnel kept"
		return
	fi
	if [[ -n ${T_BOOT[$i]} ]]; then
		boot_drop "${T_NAME[$i]}" || {
			term_close "tunnel kept: its automatic start could not be taken away" "$RE"
			return
		}
	elif [[ ${T_ALIVE[$i]} == alive ]]; then
		tun_down "${T_NAME[$i]}" "${T_HOST[$i]}"
	fi
	while IFS='|' read -r n k s h; do
		[[ $n == "${T_NAME[$i]}" ]] && continue
		out+=("$n|$k|$s|${h%$'\r'}")
	done <"$TUN_FILE"
	if ((${#out[@]})); then printf '%s\n' "${out[@]}" >"$TUN_FILE"; else : >"$TUN_FILE"; fi
	term_close "${T_NAME[$i]} removed" "$GR"
}

tun_view() { # index
	local i=$1
	tun_pidfile "${T_NAME[$i]}"
	printf 'Tunnel %s (%s)\n\n' "${T_NAME[$i]}" "${T_SRC[$i]}"
	case ${T_KIND[$i]} in
	L) printf '  ssh -f -N -L %s %s\n' "${T_SPEC[$i]}" "${T_HOST[$i]}" ;;
	R) printf '  ssh -f -N -R %s %s\n' "${T_SPEC[$i]}" "${T_HOST[$i]}" ;;
	D) printf '  ssh -f -N -D %s %s\n' "${T_SPEC[$i]}" "${T_HOST[$i]}" ;;
	*) printf '  ssh -f -N %s   (forwards: %s)\n' "${T_HOST[$i]}" "${T_SPEC[$i]}" ;;
	esac
	if [[ -n ${T_BOOT[$i]} ]] && boot_name "${T_NAME[$i]}"; then
		printf '\nStarts by itself through %s:\n\n' "$BN"
		[[ -n $BF ]] && sed 's/^/  /' "$BF"
		[[ $BK == systemd ]] && printf '\n' && systemctl --user status --no-pager -n 20 "$BN" 2>&1 | sed 's/^/  /'
		return 0
	fi
	printf '\ncontrol socket %s\n' "$TCS"
	if [[ ${T_ALIVE[$i]} == alive ]]; then
		printf 'state          alive, pid %s, since %s\n' "${T_PID[$i]}" "${T_SINCE[$i]}"
		ssh_x -S "$TCS" -O check "${T_HOST[$i]}" 2>&1 | sed 's/^/  /'
	else
		printf 'state          stopped\n'
	fi
}

# --- Many hosts: tags, commands, facts ------------------------------------------------
# What F asks a host, one value per line. Sent on stdin to `sh -s`, so nothing has
# to survive the quoting of the login shell there.
# shellcheck disable=SC2016 # expanded on the host
FACTS_SH='
LC_ALL=C; PATH=$PATH:/sbin:/usr/sbin; export LC_ALL PATH
if [ -r /etc/os-release ]; then os=$(. /etc/os-release && echo "$PRETTY_NAME")
elif os=$(sw_vers -productVersion 2>/dev/null); then os="macOS $os"
else os=$(uname -s); fi
echo "cf|os|$os"
echo "cf|kernel|$(uname -rm)"
if [ -r /proc/uptime ]; then read -r u x </proc/uptime; u=${u%%.*}
else u=$(sysctl -n kern.boottime 2>/dev/null); u=${u#*sec = }; u=$(($(date +%s) - ${u%%,*})); fi
echo "cf|up|$u"
if [ -r /proc/loadavg ]; then read -r l x </proc/loadavg
else l=$(sysctl -n vm.loadavg 2>/dev/null); l=${l#*\{ }; l=${l%% *}; fi
echo "cf|load|$l"
echo "cf|cpus|$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null)"
if [ -r /proc/meminfo ]; then
	while read -r k v x; do case $k in MemTotal:) echo "cf|mem|$v" ;; MemAvailable:) echo "cf|avail|$v" ;; esac; done </proc/meminfo
else m=$(sysctl -n hw.memsize 2>/dev/null) && echo "cf|mem|$((m / 1024))"; fi
df -kP / 2>/dev/null | while read -r a b c d e f; do case $b in [0-9]*) echo "cf|disk|$b|${e%\%}" ;; esac; done
echo "cf|end"'

facts_reset() { FX_A=() FX_T=() FX_OS=() FX_KRN=() FX_UP=() FX_LOAD=() FX_CPU=() FX_MT=() FX_MA=() FX_DT=() FX_DP=(); }

facts_add() { # alias time os kernel up load cpus mem avail disk used% : in place of the alias's older row
	local i v n=${#FX_A[@]}
	[[ -n $1 && $2 =~ ^[0-9]+$ ]] || return 0
	for ((i = 0; i < ${#FX_A[@]}; i++)); do [[ ${FX_A[$i]} == "$1" ]] && n=$i; done
	for v in "$5" "$7" "$8" "$9" "${10}" "${11}"; do [[ -z $v || $v =~ ^[0-9]{1,15}$ ]] || return 0; done
	FX_A[n]=$1 FX_T[n]=$2 FX_OS[n]=$3 FX_KRN[n]=$4 FX_UP[n]=$5 FX_LOAD[n]=$6 FX_CPU[n]=$7
	FX_MT[n]=$8 FX_MA[n]=$9 FX_DT[n]=${10} FX_DP[n]=${11}
}

facts_map() { # H_FACT, each host's row in the facts ("" = never asked)
	local j k
	for ((j = 0; j < ${#H_ALIAS[@]}; j++)); do
		H_FACT[j]=""
		for ((k = 0; k < ${#FX_A[@]}; k++)); do
			[[ ${FX_A[$k]} == "${H_ALIAS[$j]%% *}" ]] && H_FACT[j]=$k && break
		done
	done
}

facts_parse() { # alias time ; stdin: what FACTS_SH printed -> its M line; 1 when it did not run to the end
	local tag k v w os="" krn="" up="" load="" cpus="" mt="" ma="" dt="" dp="" end=0
	while IFS='|' read -r tag k v w; do
		[[ $tag == cf ]] || continue # a login script may print something first
		v=${v//[[:cntrl:]]/} w=${w//[[:cntrl:]]/}
		case $k in
		os) os=${v:0:80} ;;
		kernel) krn=${v:0:80} ;;
		load) [[ $v =~ ^[0-9]+\.[0-9]+$ ]] && load=$v ;;
		end) end=1 ;;
		*)
			[[ $v =~ ^[0-9]{1,15}$ ]] || continue
			case $k in
			up) up=$v ;; cpus) cpus=$v ;; mem) mt=$v ;; avail) ma=$v ;;
			disk) [[ $w =~ ^[0-9]{1,3}$ ]] && dt=$v dp=$w ;;
			esac
			;;
		esac
	done
	((end)) || return 1
	printf 'M|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$1" "$2" "$os" "$krn" "$up" "$load" "$cpus" "$mt" "$ma" "$dt" "$dp"
}

span_of() { # seconds -> SPN ("40s", "5m", "3h", "12d")
	local s=$1
	((s < 0)) && s=0
	if ((s < 60)); then
		SPN="${s}s"
	elif ((s < 3600)); then
		SPN="$((s / 60))m"
	elif ((s < 86400)); then
		SPN="$((s / 3600))h"
	else
		SPN="$((s / 86400))d"
	fi
}

fan() ( # dir fn host… : fn HOST DIR/N for each, eight hosts at a time; stdout of each in DIR/N
	tmpd=$1 fn=$2 i=0
	shift 2
	for a; do
		"$fn" "$a" "$tmpd/$i" >"$tmpd/$i" &
		i=$((i + 1))
		((i % 8)) || wait
	done
	wait # a subshell: run_shown keeps a job of its own in the other one
)

why_of() { # exit-code output -> WS (state) / WM (message) of a login that failed
	local out=$2
	WS=down
	case $out in
	*"IDENTIFICATION HAS CHANGED"*) WS=changed WM="host key CHANGED — check before trusting it" ;;
	*"Permission denied"*) WS=auth WM="server up — key not accepted (K copies a key)" ;;
	*"Host key verification failed"* | *"host key is known"*) WS=hostkey WM="host key not in known_hosts (KNOWN sheet: i adds it)" ;;
	*"Could not resolve"*) WM="name does not resolve" ;;
	*refused*) WM="connection refused" ;;
	*"timed out"* | *Timeout*) WM="connection timed out" ;;
	*)
		out=${out%%$'\n'*}
		ctl_clean WM "${out:-failed (code $1)}"
		;;
	esac
}

facts_one() { # alias file : an M line, or X with the reason
	local raw=$2.raw rc now
	printf 'main() {\n%s\n}\nmain </dev/null\n' "$FACTS_SH" | ut_tmo 15 ssh_q -- "$1" 'sh -s' 2>"$raw.err" | head -c 20000 >"$raw"
	rc=${PIPESTATUS[1]}
	now=${EPOCHSECONDS:-$(date +%s)}
	if ! facts_parse "$1" "$now" <"$raw"; then
		if ((rc == 0 || (rc != 255 && rc != 124))); then
			WS=ok WM="logged in, but there is no POSIX shell (sh) to ask"
		else why_of "$rc" "$(tr -d '\r' <"$raw.err")"; fi
		printf 'X|%s|%s|%s\n' "$1" "$WS" "${WM//|/¦}"
	fi
	rm -f -- "$raw" "$raw.err"
}

facts_job() { # alias… : their facts, and the cache file with them in it
	local d i=0 l a b new
	d=$(mktemp -d "${TMPDIR:-/tmp}/ssh-facts.XXXXXX") || return 1
	# shellcheck disable=SC2064
	trap "rm -rf -- '$d'" EXIT
	fan "$d" facts_one "$@"
	new=$'\n'
	for ((i = 0; i < $#; i++)); do
		IFS= read -r l <"$d/$i" || continue
		printf '%s\n' "$l"
		[[ $l == M\|* ]] && new+="$l"$'\n'
	done
	[[ $new != $'\n' ]] || return 0
	{
		printf '# What the ssh tool was told by F: alias, time, system, kernel, uptime, load, CPUs, memory, disk\n'
		[[ -r $FACTS_FILE ]] && while IFS='|' read -r a b l; do
			[[ $a == M && $new != *$'\n'"M|$b|"* ]] && printf '%s|%s|%s\n' "$a" "$b" "$l"
		done <"$FACTS_FILE"
		printf '%s' "${new#$'\n'}"
	} >"$d/new" && (umask 077 && cat -- "$d/new" >"$FACTS_FILE.tmp") && mv -f -- "$FACTS_FILE.tmp" "$FACTS_FILE"
	return 0
}

facts_take() { # stdin: output of facts_job -> FN asked, FOK answered, FLAST the last reason
	local tag a b c d e f g h i j k
	FN=0 FOK=0 FLAST=""
	while IFS='|' read -r tag a b c d e f g h i j k; do
		case $tag in
		M)
			facts_add "$a" "$b" "$c" "$d" "$e" "$f" "$g" "$h" "$i" "$j" "$k"
			reach_set "$a" ok "connected and logged in (key auth)"
			FOK=$((FOK + 1))
			;;
		X)
			reach_set "$a" "$b" "$c"
			FLAST="$a: $c"
			;;
		*) continue ;;
		esac
		FN=$((FN + 1))
	done
	facts_map
}

# Hosts an action works on. From the screen: the marked ones, else the selected one.
# From a script: "web,db1", "tag:prod" or "all".
host_add() { # index : into HI, once each, never a pattern
	local k
	((H_WILD[$1])) && return 0
	for k in ${HI[@]+"${HI[@]}"}; do ((k == $1)) && return 0; done
	HI+=("$1")
}

hosts_marked() { # what -> HI ; 1 (said) when there is none
	local i
	HI=()
	((SHEET == 0)) || {
		not_here "${EV#KEY:}" "$1 works on the HOSTS sheet"
		return 1
	}
	if ((NMARK)); then
		for ((i = 0; i < ${#H_ALIAS[@]}; i++)); do
			item_key 0 "$i"
			[[ -n $IK && $MARKS == *" $IK "* ]] && host_add "$i"
		done
	elif sel_gi; then
		host_add "$GI"
	fi
	((${#HI[@]})) && return 0
	toast "$1 needs a host, not a pattern" "$YE"
	return 1
}

hosts_named() { # "web,tag:prod,all" -> HI ; 1 = HBAD names nothing
	local w i t n
	local -a ws=()
	HI=()
	IFS=$' \t,' read -r -a ws <<<"$1"
	for w in ${ws[@]+"${ws[@]}"}; do
		n=${#HI[@]} t=0
		for ((i = 0; i < ${#H_ALIAS[@]}; i++)); do
			((H_WILD[i])) && continue
			case $w in
			all) ;;
			tag:?*) [[ " ${H_TAGS[$i]} ${H_FTAGS[$i]} " == *" ${w#tag:} "* ]] || continue ;;
			*) [[ " ${H_ALIAS[$i]} " == *" $w "* ]] || continue ;;
			esac
			t=1
			host_add "$i"
		done
		((t)) && continue
		HBAD=$w
		return 1
	done
	HBAD=$1
	((${#HI[@]}))
}

names_of() { # index… -> NMS, their aliases with spaces between, and NMA as a list
	local i
	NMS="" NMA=()
	for i; do NMA+=("${H_ALIAS[$i]%% *}"); done
	NMS="${NMA[*]:-}"
}

prod_ask() { # index… : after a yes. 0 when none of these hosts is a production machine, or its name was typed
	local i p="" w="" r=${TOOLBOX_REMOTE:-}
	((PROD_ON)) && return 0 # this machine is one: the yes asked for its name
	for i; do
		for w in "${H_ALIAS[$i]%% *}" "${H_HN[$i]}"; do
			TOOLBOX_REMOTE=$w
			[[ -n $w ]] && prod_set && ((PROD_ON)) && p=${H_ALIAS[$i]%% *} && break 2
		done
	done
	TOOLBOX_REMOTE=$r
	prod_set
	[[ -n $p ]] || return 0
	ask_name w "  PROD: type $p to go on: " "$p"
	[[ $w == "$p" ]] && return 0
	printf '  %snot confirmed: nothing was done%s\n' "$YE" "$R"
	return 1
}

# --- Run a command (X)
RUN_D="" RUN_CMD="" RUN_TMO=60
run_one() { # alias file : RUN_CMD there; "code seconds" on stdout, the output in FILE.raw
	local raw=$2.raw rc t=${EPOCHSECONDS:-$(date +%s)}
	ut_tmo "$RUN_TMO" ssh_q -- "$1" "$RUN_CMD" </dev/null 2>&1 | head -c 1048576 >"$raw"
	rc=${PIPESTATUS[0]}
	printf '%s %s\n' "$rc" "$((${EPOCHSECONDS:-$(date +%s)} - t))"
}

text_clean() { # stdin -> stdout without control characters and escape codes
	tr -d '\000\r' | LC_ALL=C awk '{
		gsub(/\033\[[0-9;?]*[ -\/]*[@-~]/, "")
		gsub(/\302[\200-\237]/, "?")
		gsub(/[\001-\010\013-\037\177]/, "?")
		print
	}'
}

hosts_run() { # command alias… : in parallel, then one line per host; 1 when one of them failed
	local i=0 rc sec bad=0 h l tmpd=$RUN_D
	RUN_CMD=$1
	shift
	fan "$tmpd" run_one "$@"
	printf '  %-24s %-9s %5s  %s\n' HOST RESULT TIME "FIRST LINE"
	for h; do
		rc="?" sec=0 l=""
		read -r rc sec <"$tmpd/$i"
		text_clean <"$tmpd/$i.raw" >"$tmpd/$i.txt"
		IFS= read -r l <"$tmpd/$i.txt"
		[[ $rc == 0 ]] || bad=1
		case $rc in 255) rc="ssh 255" ;; 124) rc="time out" ;; *) rc="exit $rc" ;; esac
		printf '  %-24s %-9s %4ss  %s\n' "${h:0:24}" "$rc" "$sec" "${l:0:60}"
		i=$((i + 1))
	done
	return "$bad"
}

run_report() { # alias… : everything each host said
	local i=0 h rc sec
	for h; do
		read -r rc sec <"$RUN_D/$i"
		printf '== %s  (exit %s, %ss)\n' "$h" "$rc" "$sec"
		[[ $rc == 124 ]] && printf '   no end within %s s; it may still be running there\n' "$RUN_TMO"
		[[ $rc == 255 ]] && printf '   ssh itself failed, or the command ended with 255\n'
		cat -- "$RUN_D/$i.txt"
		[[ $(wc -c <"$RUN_D/$i.raw") -ge 1048576 ]] && printf '   … cut here: only the first 1 MB was read\n'
		printf '\n'
		i=$((i + 1))
	done
}

run_go() { # command index… : show, ask once, run, report ; RC
	local cmd=$1 h tmpd
	shift
	names_of "$@"
	printf '  %scommand%s  %s\n  %son%s       %s host(s): %s\n' "$DI" "$R" "$cmd" "$DI" "$R" "$#" "$NMS"
	printf '  %slimits%s   %s s each, no questions, no agent forwarding, no terminal\n\n' "$DI" "$R" "$RUN_TMO"
	RC=1
	confirm_yes "  Run it on $# host(s)? [y/N] " && prod_ask "$@" || {
		RC=130
		return 1
	}
	bg_dir || return 1
	tmpd="$BG_DIR/run.$RANDOM$RANDOM"
	[[ -n $GATE ]] || (umask 077 && mkdir -p -- "$tmpd") || return 1
	RUN_D=$tmpd
	run_shown hosts_run "$cmd" "${NMA[@]}"
	h=$RC
	[[ -n $GATE ]] || page run_report "${NMA[@]}"
	[[ -n $GATE ]] || rm -rf -- "$tmpd"
	RC=$h
	return "$h"
}

run_check() { # form check of host_run
	[[ -n ${cmd//[[:space:]]/} ]] || {
		form_bad cmd "which command?"
		return 1
	}
	[[ $tmo =~ ^[1-9][0-9]{0,3}$ ]] || {
		form_bad tmo "seconds, 1 to 9999"
		return 1
	}
}

host_run() { # X
	local cmd tmo
	term_open "Run a command on ${#HI[@]} host(s)"
	form_new
	form_add cmd command text "" "for the login shell there; no secrets, it is visible in the process lists"
	form_add tmo "time limit" text "$RUN_TMO" "seconds per host"
	form_run Continue run_check || {
		term_close "nothing was run"
		return
	}
	RUN_TMO=$tmo
	run_go "$cmd" "${HI[@]}"
	MARKS=" "
	case $RC in
	0) term_close "the command worked on ${#HI[@]} host(s)" "$GR" ;;
	130) term_close "nothing was run" ;;
	*) term_close "the command failed on some hosts" "$YE" ;;
	esac
}

# --- Tags (t)
tags_new() { # current spec -> TAGS. "web prod" = exactly these, "+web -old" = add and take off ; 1 = TBAD is no tag
	local w v out=" $1 " rel=1
	local -a ws=()
	IFS=$' \t,' read -r -a ws <<<"$2"
	for w in ${ws[@]+"${ws[@]}"}; do [[ $w == [+-]* ]] || rel=0; done
	((rel && ${#ws[@]})) || out=" "
	for w in ${ws[@]+"${ws[@]}"}; do
		v=${w#[+-]}
		[[ $v =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]] || {
			TBAD=$w
			return 1
		}
		out=${out/ $v / }
		[[ $w == -* ]] || out+="$v "
	done
	trim_to TAGS "$out"
}

tags_line_put() { # host-line tags : in CL, the "# tags:" comment of that block
	local L=$1 j ind
	blk_range "$L"
	ind=${CL[$((L - 1))]%%[![:space:]]*}
	for ((j = BS; j < L; j++)); do
		sk_tags_line "${CL[$((j - 1))]}" || continue
		if [[ -n $2 ]]; then CL[j - 1]="${ind}# tags: $2${EOL}"; else cl_cut "$j" "$j"; fi
		return 0
	done
	[[ -n $2 ]] && cl_put "$L" "${ind}# tags: $2${EOL}"
	return 0
}

tags_write() { # spec index… : show, ask, write each file once ; 0 written, 1 refused or failed, 2 nothing to change
	local spec=$1 i k f n=0 files=$'\n' bad=0
	local -a todo=() new=()
	shift
	for i; do
		tags_new "${H_TAGS[$i]}" "$spec" || {
			printf '  %s"%s" cannot be a tag: letters, digits, dot, dash and underscore.%s\n' "$YE" "$TBAD" "$R"
			return 1
		}
		[[ $TAGS == "${H_TAGS[$i]}" ]] && continue
		todo+=("$i") new+=("$TAGS")
		printf '    %-24s %s%s → %s%s\n' "${H_ALIAS[$i]%% *}" "$A" "${H_TAGS[$i]:-(none)}" "${TAGS:-(none)}" "$R"
	done
	((${#todo[@]})) || return 2
	printf '\n  %sKept as a comment above the Host line:  # tags: web prod%s\n\n' "$DI" "$R"
	confirm_yes "  Write it to the config? (a backup is kept) [y/N] " || return 1
	for i in "${todo[@]}"; do
		f=${H_FILE[$i]}
		[[ $files == *$'\n'"$f"$'\n'* ]] && continue
		files+="$f"$'\n'
		cfg_load "$f"
		for ((k = ${#todo[@]} - 1; k >= 0; k--)); do # from the end: the lines above stay where they are
			n=${todo[$k]}
			[[ ${H_FILE[$n]} == "$f" ]] || continue
			block_at "${H_LINE[$n]}" "${H_ALIAS[$n]}" || return 1
			tags_line_put "${H_LINE[$n]}" "${new[$k]}"
		done
		cfg_save "$f" || bad=1
		[[ $GATE == dry ]] && bad=0
	done
	return "$bad"
}

host_tags() { # t
	local tags="" add="" off="" spec rc
	if ((${#HI[@]} == 1)); then
		term_open "Tags — ${H_ALIAS[${HI[0]}]%% *}"
		form_new
		form_add tags tags text "${H_TAGS[${HI[0]}]}" "words, e.g. web prod; empty = none. /tag:web finds them, a then marks them"
	else
		term_open "Tags — ${#HI[@]} hosts"
		form_new
		form_add add "add" text "" "words, e.g. web prod"
		form_add off "take off" text "" "words"
	fi
	[[ -n ${H_FTAGS[${HI[0]}]} ]] && form_note "hosts.conf (fleet tool) also gives ${H_ALIAS[${HI[0]}]%% *}: ${H_FTAGS[${HI[0]}]}. That file is not changed here."
	form_run Continue || {
		term_close "tags unchanged"
		return
	}
	spec=$tags
	if ((${#HI[@]} > 1)); then
		spec=""
		for rc in ${add//,/ }; do spec+="+$rc "; done
		for rc in ${off//,/ }; do spec+="-$rc "; done
		[[ -n $spec ]] || {
			term_close "tags unchanged"
			return
		}
	fi
	printf '\n'
	tags_write "$spec" "${HI[@]}"
	rc=$?
	MARKS=" "
	case $rc in
	0) term_close "tags written" "$GR" ;;
	2) term_close "the tags are already like that" ;;
	*) term_close "tags not changed" "$YE" ;;
	esac
}

# --- Copy files (f) -----------------------------------------------------------------------
# What is at the place the user named on the host. P and B are put in front.
# shellcheck disable=SC2016
XFER_SH='
case $P in "~" | "") P=$HOME ;; "~/"*) P=$HOME/${P#"~/"} ;; /*) ;; *) P=$HOME/$P ;; esac
while :; do case $P in ?*/) P=${P%/} ;; *) break ;; esac; done
kind() {
	if [ -d "$1" ]; then echo dir; elif [ -f "$1" ]; then echo file
	elif [ -e "$1" ] || [ -L "$1" ]; then echo other; else echo none; fi
}
echo "cx|path|$P"
echo "cx|is|$(kind "$P")"
[ -z "$B" ] || echo "cx|in|$(kind "${P%/}/$B")"
[ -r "$P" ] && echo "cx|read|1"
d=${P%/*}; [ -d "${d:-/}" ] && echo "cx|parent|1"
command -v rsync >/dev/null 2>&1 && echo "cx|rsync|1"
echo "cx|end"'

rpath_ok() { # a path on a host: what an old scp would hand to a shell there is refused
	case $1 in
	*[][\*\?\{\}\$\`\"\'\\\;\|\&\<\>\(\)\!\#[:cntrl:]]* | "~"[!/]*) return 1 ;;
	esac
	# scp before OpenSSH 9 splits it at the blanks.
	[[ $1 != *" "* ]] && return 0
	local v=${SSH_VER#OpenSSH_}
	v=${v%%.*}
	[[ $v =~ ^[0-9]+$ ]] && ((v >= 9))
}

xfer_look() { # alias path base -> XP (full path) XIS XIN XREAD XPAR XRS ; 1 = no answer (said)
	local tag k v end=0 out
	XP="" XIS="" XIN=none XREAD=0 XPAR=0 XRS=0
	out=$(printf "main() {\nP='%s'\nB='%s'\n%s\n}\nmain </dev/null\n" "$2" "$3" "$XFER_SH" | ut_tmo 20 ssh_q -- "$1" 'sh -s' 2>&1 | head -c 20000)
	while IFS='|' read -r tag k v; do
		v=${v%$'\r'}
		[[ $tag == cx ]] || continue
		case $k in path) XP=$v ;; is) XIS=$v ;; in) XIN=$v ;; read) XREAD=1 ;; parent) XPAR=1 ;; rsync) XRS=1 ;; end) end=1 ;; esac
	done <<<"$out"
	if ((! end)); then
		why_of 255 "$out"
		printf '  %s%s: %s%s\n' "$YE" "$1" "$WM" "$R"
		return 1
	fi
	[[ $XP == /* ]] && rpath_ok "$XP" && return 0
	printf '  %sThe path there has characters that cannot be passed on safely.%s\n' "$YE" "$R"
	return 1
}

# Named ssh_…: run_shown leaves them the terminal, so the progress shows.
ssh_scp() { SSH_ASKPASS=false SSH_ASKPASS_REQUIRE=force scp ${SSH_F[@]+"${SSH_F[@]}"} "${Q_OPTS[@]}" -r -p "$1" "$2"; }
ssh_rsync() {
	local w rsh="ssh"
	for w in ${SSH_F[@]+"${SSH_F[@]}"} "${Q_OPTS[@]}"; do
		if [[ $w == *" "* ]]; then rsh+=" '$w'"; else rsh+=" $w"; fi
	done
	SSH_ASKPASS=false SSH_ASKPASS_REQUIRE=force rsync -rlpt --partial --progress -e "$rsh" -- "$1" "$2"
}

xfer_over() { # what-is-replaced name : 0 = replace it
	local w=""
	printf '  %s%s exists.%s %s\n' "$YE" "$1" "$R" "Files with the same name are replaced; there is no copy of the old ones."
	if ((CLI_ON)); then # --yes alone does not cover it
		ask_name w "  type $2 to replace it: " "$2"
		[[ $w == "$2" ]]
	else
		confirm_yes "  Replace it? [y/N] "
	fi
}

xfer_run() { # from to source-is-dir target-is-new : rsync when both sides have it (it can continue), else scp
	local from=$1 to=$2
	if ((XRS)) && command -v rsync >/dev/null 2>&1 && [[ $from$to != *" "* ]]; then
		(($3 && $4)) && from+=/ to+=/ # a folder under a new name: its contents
		run_shown ssh_rsync "$from" "$to"
	else
		run_shown ssh_scp "$from" "$to"
	fi
}

xfer_send() { # index local remote ; 0 done, 2 refused, else the exit code
	local a=${H_ALIAS[$1]%% *} src=${2%/} base to dir=0 new=0
	[[ $src == /* ]] || src=$PWD/$src
	[[ -r $src && (-f $src || -d $src) ]] || {
		printf '  %s%s is not a readable file or folder.%s\n' "$YE" "$src" "$R"
		return 2
	}
	[[ -d $src ]] && dir=1
	base=${src##*/}
	rpath_ok "${3:-~}" && rpath_ok "$base" && [[ $base != "~"* ]] || {
		printf '  %sA name on the host may not have shell characters in it (nor blanks with scp before OpenSSH 9).%s\n' "$YE" "$R"
		return 2
	}
	xfer_look "$a" "${3:-~}" "$base" || return 2
	to=$XP
	case $XIS in
	dir)
		if [[ $XIN == other || ($XIN == file && $dir -eq 1) || ($XIN == dir && $dir -eq 0) ]]; then
			printf '  %s%s/%s is there already and is not the same kind of thing.%s\n' "$YE" "${XP%/}" "$base" "$R"
			return 2
		fi
		[[ $XIN == none ]] || xfer_over "$a:${XP%/}/$base" "$base" || return 2
		to="${XP%/}/"
		;;
	none)
		((XPAR)) || {
			printf '  %sThere is no folder %s on %s.%s\n' "$YE" "${XP%/*}" "$a" "$R"
			return 2
		}
		new=1
		;;
	file)
		((dir)) && {
			printf '  %s%s is a file, not a folder.%s\n' "$YE" "$XP" "$R"
			return 2
		}
		xfer_over "$a:$XP" "${XP##*/}" || return 2
		;;
	*)
		printf '  %s%s on %s is neither a file nor a folder.%s\n' "$YE" "$XP" "$a" "$R"
		return 2
		;;
	esac
	prod_ask "$1" || return 2
	xfer_run "$src" "$a:$to" "$dir" "$new"
}

xfer_fetch() { # index remote local-folder ; 0 done, 2 refused, else the exit code
	local a=${H_ALIAS[$1]%% *} to=${3:-$PWD} base dir=0
	exp_home "$to"
	to=$EP
	[[ $to == /* ]] || to=$PWD/$to
	[[ -d $to && -w $to ]] || {
		printf '  %s%s is not a folder that can be written to.%s\n' "$YE" "$to" "$R"
		return 2
	}
	[[ -n $2 ]] && rpath_ok "$2" || {
		printf '  %sA name on the host may not have shell characters in it (nor blanks with scp before OpenSSH 9).%s\n' "$YE" "$R"
		return 2
	}
	xfer_look "$a" "$2" "" || return 2
	case $XIS in
	dir) dir=1 ;;
	file) ;;
	*)
		printf '  %sThere is no file or folder %s on %s.%s\n' "$YE" "$XP" "$a" "$R"
		return 2
		;;
	esac
	((XREAD)) || {
		printf '  %s%s on %s is not readable for your account.%s\n' "$YE" "$XP" "$a" "$R"
		return 2
	}
	base=${XP##*/}
	[[ -n $base ]] || {
		printf '  %sThe whole system is not copied; name a folder.%s\n' "$YE" "$R"
		return 2
	}
	to="${to%/}/$base"
	if [[ -e $to || -L $to ]]; then
		if [[ -L $to || (-d $to && $dir -eq 0) || (! -d $to && $dir -eq 1) ]]; then
			printf '  %s%s is there already and is not the same kind of thing.%s\n' "$YE" "$to" "$R"
			return 2
		fi
		xfer_over "$to" "$base" || return 2
	fi
	xfer_run "$a:$XP" "${to%/*}/" "$dir" 0
}

xfer_live() { # form hook
	if [[ $way == "to the host" ]]; then
		form_off src 0 && form_off dst 0 && form_off rsrc 1 && form_off ldst 1
	else
		form_off src 1 && form_off dst 1 && form_off rsrc 0 && form_off ldst 0
	fi
}

xfer_check() { # form check
	[[ $way == "to the host" || -n $rsrc ]] || {
		form_bad rsrc "which file or folder?"
		return 1
	}
}

host_files() { # f
	local i=$GI a=${H_ALIAS[$GI]%% *} way src dst rsrc ldst
	term_open "Copy files — $a"
	form_new
	form_add way direction pick "" "" "to the host|from the host"
	form_add src "file here" text "" "a file or folder; empty = choose a file on the next page"
	form_add dst "to there" text "~" "a folder on the host, or a new name; ~ is your home folder"
	form_add rsrc "file there" text "" "a file or folder on the host, e.g. ~/app.log or /etc/hosts"
	form_add ldst "to folder" text "$PWD" "a folder on this machine"
	form_run Continue xfer_check xfer_live || {
		term_close "nothing was copied"
		return
	}
	if [[ $way == "to the host" ]]; then
		if [[ -z $src ]]; then
			pick_file src || {
				term_close "nothing was copied"
				return
			}
		fi
		exp_home "$src"
		xfer_send "$i" "$EP" "$dst"
	else
		xfer_fetch "$i" "$rsrc" "$ldst"
	fi
	case $? in
	0) term_close "copied" "$GR" ;;
	2) term_close "nothing was copied" "$YE" ;;
	*) term_close "the copy failed: a part of it may be there" "$RE" ;;
	esac
}

# --- Certificates (S) ------------------------------------------------------------------
cert_scan() { # name now local-time ; stdin: ssh-keygen -L -> its C line
	local raw l v k="" kind=user id="" ser="" from="" to="" who="" ca="" opt="" st=ok days=""
	while IFS= read -r raw; do
		raw=${raw%$'\r'}
		trim_to l "$raw"
		if [[ $raw == "                "* ]]; then # an entry of the list above it
			case $k in who) who+="${who:+, }$l" ;; opt) opt+="${opt:+, }$l" ;; esac
			continue
		fi
		k=""
		case $l in
		Type:*) [[ $l == *" host certificate" ]] && kind=host ;;
		"Signing CA:"*)
			ca=${l#*: }
			ca=${ca%% (using*}
			;;
		"Key ID:"*)
			id=${l#*: }
			id=${id#\"}
			id=${id%\"}
			;;
		Serial:*) ser=${l#*: } ;;
		"Valid: from "*)
			v=${l#*from }
			from=${v%% *} to=${v##* }
			;;
		"Valid: after "*) from=${l##* } to=forever ;;
		"Valid: before "*) to=${l##* } ;;
		"Valid: forever"*) to=forever ;;
		Principals:*) k=who ;;
		"Critical Options:"* | Extensions:*) k=opt ;;
		esac
	done
	[[ -n $to ]] || return 0
	if [[ $to != forever && ! $to > $3 ]]; then
		st=expired
	elif [[ -n $from && $from > $3 ]]; then
		st=early
	fi
	if [[ $to != forever && -n ${_DT_LIB_LOADED:-} ]] && dt_from_iso "${to%%T*}"; then
		days=$((CIV - $2 / 86400))
		((days < 0)) && days=0
	fi
	for v in id who ca opt; do printf -v "$v" '%s' "${!v//|/¦}"; done
	printf 'C|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$1" "$kind" "$id" "$ser" "$from" "$to" "$days" "$st" "$who" "$ca" "$opt"
}

sign_live() { # form hook
	FORM_NOTES=()
	if [[ $kind == user ]]; then
		form_note "For a person: a server that trusts the CA (TrustedUserCAKeys in sshd_config) lets this key log in as the accounts named."
	else
		form_note "For a server's host key: clients with \"@cert-authority * <CA key>\" in known_hosts trust it without asking."
	fi
	[[ $valid == forever ]] && form_note "forever: only a revocation list (RevokedKeys) can end it."
	return 0
}

sign_check() { # form check
	who=${who//[[:space:]]/,}
	while [[ $who == *,,* ]]; do who=${who//,,/,}; done
	who=${who#,} who=${who%,}
	[[ $who =~ ^[A-Za-z0-9_.@:*-]+(,[A-Za-z0-9_.@:*-]+)*$ ]] || {
		form_bad who "names with commas between; without any it would be valid for everybody"
		return 1
	}
	[[ $valid == forever || $valid =~ ^\+([0-9]{1,6}[smhdw])+$ ]] || {
		form_bad valid "like +52w, +30d, +12h, or forever"
		return 1
	}
	[[ -n $id && $id != -* ]] || {
		form_bad id "a name for the server's log"
		return 1
	}
}

key_sign() { # S
	local i=$GI k def="" opts="" ca="" kind who id valid what pub="" cert ser v
	local -a args=()
	[[ -n ${K_PUB[$i]} && ${K_STATE[$i]} != cert ]] || {
		toast "S signs a public key; this row has none of its own" "$YE"
		return
	}
	for ((k = 0; k < ${#K_NAME[@]}; k++)); do
		[[ -n ${K_PRIV[$k]} ]] && ((k != i)) || continue
		opts+="${opts:+|}${K_NAME[$k]}"
		[[ -z $def && ${K_NAME[$k]} == *[cC][aA]* ]] && def=${K_NAME[$k]}
	done
	[[ -n $opts ]] || {
		toast "signing needs a second key as the CA — i makes one, e.g. user_ca" "$YE"
		return
	}
	term_open "Sign — ${K_NAME[$i]}"
	form_new
	form_add ca "CA key" pick "$def" "the key that signs; keep it offline or behind a passphrase" "$opts"
	form_add what sign pick "" "" "${K_NAME[$i]}|another .pub file"
	form_add kind "for a" pick user "" "user|host"
	form_add who "valid for" text "${USER:-${USERNAME:-}}" "login names (user) or host names (host), commas between"
	form_add valid "valid" text "+52w" "from now: s m h d w, e.g. +30d or +1w2d; forever"
	form_add id "identity" text "${K_CMT[$i]:-${K_NAME[$i]}}" "written to the server's log at each login"
	form_run Continue sign_check sign_live || {
		term_close "nothing was signed"
		return
	}
	for ((k = 0; k < ${#K_NAME[@]}; k++)); do [[ ${K_NAME[$k]} == "$ca" && -n ${K_PRIV[$k]} ]] && ca=${K_PRIV[$k]}; done
	pub=${K_PUB[$i]}
	if [[ $what != "${K_NAME[$i]}" ]]; then
		pick_file pub "$SSH_DIR" "*.pub" || {
			term_close "nothing was signed"
			return
		}
	fi
	[[ $pub == *.pub && $pub != *-cert.pub ]] || {
		printf '  %sThat is not a plain .pub file.%s\n' "$YE" "$R"
		term_close "nothing was signed" "$YE"
		return
	}
	cert="${pub%.pub}-cert.pub"
	ser=$(date +%s)
	[[ $kind == host ]] && args=(-h)
	v=$valid
	[[ $v == forever ]] && v=always:forever
	printf '  key     %s\n  CA      %s\n  for     %s %s\n  valid   %s\n  writes  %s\n\n' "$pub" "$ca" "$kind" "$who" "$valid" "$cert"
	if [[ -e $cert ]]; then printf '  %sThe certificate that is there now is kept as %s.bak-<time>.%s\n' "$YE" "${cert##*/}" "$R"; fi
	confirm_yes "  Sign it? [y/N] " || {
		term_close "nothing was signed"
		return
	}
	if [[ -e $cert ]]; then
		stamp
		run_shown cp -p -- "$cert" "$cert.bak-$STAMP" || {
			term_close "nothing was signed" "$RE"
			return
		}
	fi
	if run_shown ssh-keygen -s "$ca" -I "$id" -n "$who" -V "$v" -z "$ser" ${args[@]+"${args[@]}"} "$pub"; then
		if [[ -n $GATE ]]; then
			term_close "nothing was signed"
			return
		fi
		GATE_READ=1 run_shown ssh-keygen -L -f "$cert"
		if [[ $kind == user ]]; then
			printf '  %sssh offers it by itself next to its key. The server needs the CA: TrustedUserCAKeys with %s.pub%s\n' "$DI" "${ca##*/}" "$R"
		else
			printf '  %sOn the server: HostCertificate %s in sshd_config.%s\n' "$DI" "${cert##*/}" "$R"
		fi
		term_close "${cert##*/} written" "$GR"
	else
		term_close "nothing was signed" "$RE"
	fi
}

# --- Replace a key on every host (R on KEYS) ---------------------------------------------
# New key beside the old one -> its line added on each host with the login that works
# today -> a login that offers ONLY the new key -> the files change places here -> the old
# line is removed on each host, over that same only-new login. Any doubt about a host
# (no answer, several old lines, a forced command, an unknown file) leaves its old line alone.
#
# The remote half: MODE add|del, OB old key, NT NB new type and key, NC comment in front.
ROT_SH='
	f=$HOME/.ssh/authorized_keys
	refuse() { echo "cr|no|$1"; }
	[ -f "$f" ] && [ ! -L "$f" ] && [ -r "$f" ] && [ -w "$f" ] && [ -w "$HOME/.ssh" ] || { refuse "~/.ssh/authorized_keys is missing, a link, or not yours to change"; return; }
	set -- $(awk -v o="$OB" -v n="$NB" "/^[ \t]*#/ { next } { a = b = 0; for (i = 1; i <= NF; i++) { if (\$i == o) a = 1; if (\$i == n) b = 1 } x += a; y += b } END { print x + 0, y + 0 }" "$f")
	if [ "$MODE" = add ] && [ "$2" -gt 0 ]; then echo "cr|ok|the new key was there already"; return; fi
	if [ "$MODE" = del ] && [ "$2" -eq 0 ]; then refuse "the new key is not in ~/.ssh/authorized_keys"; return; fi
	if [ "$1" -eq 0 ]; then
		if [ "$MODE" = del ]; then echo "cr|ok|the old key was gone already"; else echo "cr|none|the old key is not in ~/.ssh/authorized_keys"; fi
		return
	fi
	[ "$1" -eq 1 ] || { refuse "$1 lines hold the old key"; return; }
	old=$(awk -v o="$OB" "/^[ \t]*#/ { next } { for (i = 1; i <= NF; i++) if (\$i == o) { print; next } }" "$f")
	case $old in *" $OB"*) ;; *) refuse "the line of the old key is written in an unusual way"; return ;; esac
	pre=${old%%" $OB"*}
	case " $pre" in *" "ssh-* | *" "ecdsa-* | *" "sk-*) ;; *) refuse "the line of the old key is written in an unusual way"; return ;; esac
	opt=${pre% *}; [ "$opt" = "$pre" ] && opt=
	case $opt in *[Cc][Oo][Mm][Mm][Aa][Nn][Dd]=* | *[Cc][Ee][Rr][Tt]-[Aa][Uu]*) refuse "the old key has a forced command or is a CA: change that line by hand"; return ;; esac
	cp -p "$f" "$f.bak-cli-toolbox" || { refuse "no backup could be written"; return; }
	if [ "$MODE" = add ]; then
		[ -z "$(tail -c 1 "$f")" ] || echo >>"$f"
		if printf "%s\n" "${opt:+$opt }$NT $NB $NC" >>"$f"; then echo "cr|ok|added${opt:+ with the options of the old line}"; else refuse "the file could not be written"; fi
		return
	fi
	umask 077
	t=$f.cli-new.$$
	n=$(awk "END { print NR }" "$f")
	awk -v o="$OB" "/^[ \t]*#/ { print; next } { for (i = 1; i <= NF; i++) if (\$i == o) next; print }" "$f" >"$t.1"
	if [ "$(awk "END { print NR }" "$t.1")" = "$((n - 1))" ] && grep -qF -- "$NB" "$t.1" &&
		cp -p "$f" "$t" && cat "$t.1" >"$t" && cmp -s "$t.1" "$t" && mv -f "$t" "$f"; then
		echo "cr|ok|old line removed"
	else refuse "the new file was not complete, so the old one stayed"; fi
	rm -f "$t" "$t.1"'

pub_read() { # public-key file -> PT type, PB key ; 1 = not one line of one key
	local c
	PT="" PB=""
	IFS=$' \t' read -r PT PB c <"$1" 2>/dev/null
	PB=${PB%$'\r'}
	[[ $PT =~ ^[a-z0-9@.-]+$ && $PB =~ ^[A-Za-z0-9+/=]{60,}$ ]]
}

only_cfg() { # alias private-key -> OC, a config that reaches this host and offers this one key
	# An IdentityFile of the real config cannot be taken back with -i or -o, so the
	# settings ssh computes for the host are written out again without any key.
	local k v jump="" last rest="" pc="" w tmp
	bg_dir || return 1
	tmp="$BG_DIR/only.conf"
	OC=$tmp
	while read -r k v; do
		v=${v%$'\r'}
		case $k in
		hostname | user | port | hostkeyalias | proxycommand | userknownhostsfile | globalknownhostsfile | \
			hostkeyalgorithms | kexalgorithms | ciphers | macs | pubkeyacceptedalgorithms | pubkeyacceptedkeytypes | \
			addressfamily | bindaddress) printf '%s %s\n' "$k" "$v" ;;
		proxyjump) jump=$v ;;
		esac
	done < <(ssh_x -G -- "$1" 2>/dev/null </dev/null) >"$tmp"
	[[ -s $tmp ]] || return 1
	if [[ -n $jump && $jump != none ]]; then # the hop logs in as it always does, with the real config
		last=${jump##*,}
		[[ $jump == *,* ]] && rest=${jump%,*}
		[[ $last == ssh://* ]] || last="ssh://$last"
		for w in "${SSH_F[@]+"${SSH_F[@]}"}" ${rest:+-J "$rest"}; do [[ -n $w ]] && pc+=" '${w//%/%%}'"; done
		printf 'proxycommand ssh%s -o BatchMode=yes -o ForwardAgent=no -W [%%h]:%%p %s\n' "$pc" "'${last//%/%%}'" >>"$tmp"
	fi
	printf 'identityfile "%s"\nidentitiesonly yes\ncertificatefile none\npreferredauthentications publickey\ncontrolpath none\n' "$2" >>"$tmp"
	key_pass "$2"
	[[ $KP == no ]] && printf 'identityagent none\n' >>"$tmp" # with a passphrase the agent signs, for this key alone
	return 0
}

only_x() { # command : on the host of OC, with that key and nothing else ; stderr tells how the login went
	SSH_ASKPASS=false SSH_ASKPASS_REQUIRE=force ssh -v -F "$OC" "${Q_OPTS[@]}" -T only-this-key "$1"
}

only_login() { # alias private-key : 0 = the host let exactly this key in ; else WM says why not
	local out rc
	only_cfg "$1" "$2" || {
		WM="ssh gave no settings for this host"
		return 1
	}
	out=$(ut_tmo 20 only_x 'echo cli-login-ok' </dev/null 2>&1)
	rc=$?
	# A server that lets anybody in, or a forced command, proves nothing about the key.
	if [[ $rc == 0 && $out == *cli-login-ok* && ($out == *'using "publickey"'* || $out == *"Authentication succeeded (publickey)"*) ]]; then
		WM="login with only the new key works"
		return 0
	fi
	if ((rc == 0)); then
		WM="it logged in, but not clearly with the new key"
	else
		out=$(printf '%s\n' "$out" | grep -v '^debug')
		why_of "$rc" "$out"
		[[ $WS == auth ]] && WM="the new key is not accepted"
	fi
	return 1
}

rot_remote() { # add|del alias private-key : runs ROT_SH there -> RO (ok | none | no), RM
	local out rc l a b
	out=$({
		printf "main() {\nMODE=%s\nOB='%s'\nNT='%s'\nNB='%s'\nNC='%s'\n" "$1" "$ROT_OB" "$ROT_NT" "$ROT_NB" "$ROT_NC"
		printf '%s\n}\nmain </dev/null\n' "$ROT_SH"
	} | if [[ $1 == add ]]; then ut_tmo 30 ssh_q -- "$2" 'sh -s' 2>&1; else only_cfg "$2" "$3" && ut_tmo 30 only_x 'sh -s' 2>&1; fi)
	rc=$?
	RO=no RM=""
	while IFS='|' read -r l a b; do
		[[ $l == cr ]] || continue
		case $a in ok | none) RO=$a ;; *) RO=no ;; esac
		RM=${b//[[:cntrl:]]/}
	done <<<"$out"
	if [[ -z $RM ]]; then
		if ((rc == 255 || rc == 124)); then
			why_of "$rc" "$(printf '%s\n' "$out" | grep -v '^debug')"
			RM=$WM
		else RM="no usable answer (a forced command, or no sh there)"; fi
	fi
	act_log "$([[ $RO == no ]] && echo 1 || echo 0)" "authorized_keys on $2: $1 key ($RM)"
}

rot_line() { # code alias text
	local c=$GR
	case $1 in y) c=$YE ;; r) c=$RE ;; d) c=$DI ;; esac
	printf '  %s●%s %-24s %s\n' "$c" "$R" "${2:0:24}" "$3"
}

rot_remove() { # new-private-key alias… : the last step, host by host -> ROT_LEFT (names)
	local key=$1 h
	shift
	ROT_LEFT=""
	gate "remove the old key from authorized_keys on $*" || return 1
	for h; do
		if ! only_login "$h" "$key"; then
			rot_line y "$h" "old line left alone: $WM"
			ROT_LEFT+="${ROT_LEFT:+ }$h"
			continue
		fi
		rot_remote del "$h" "$key"
		if [[ $RO != ok ]]; then
			rot_line y "$h" "old line left alone: $RM"
			ROT_LEFT+="${ROT_LEFT:+ }$h"
		elif only_login "$h" "$key"; then
			rot_line g "$h" "$RM, the new key still logs in"
		else
			rot_line r "$h" "$RM, but then the login failed: $WM. The file before it is ~/.ssh/authorized_keys.bak-cli-toolbox there."
		fi
	done
	return 0
}

rot_pick() { # text -> HI from the field of the form; form check of both parts
	hosts_named "$hosts" && return 0
	form_bad hosts "\"${HBAD:-nothing}\" is no host of the config"
	return 1
}

rot_finish() { # the row is an old key kept by rot_start: take its line off the hosts
	local i=$GI base=${K_NAME[$GI]%.old-*} k j=-1 hosts
	for ((k = 0; k < ${#K_NAME[@]}; k++)); do [[ ${K_NAME[$k]} == "$base" && -n ${K_PRIV[$k]} && -n ${K_PUB[$k]} ]] && j=$k; done
	((j >= 0)) || {
		toast "$base is not there, so nothing shows that the old key is no longer needed" "$YE"
		return
	}
	term_open "Remove the old key — ${K_NAME[$i]}"
	hosts="${K_ALL[$j]} ${K_MAY[$j]}"
	trim_to hosts "$hosts"
	form_new
	form_add hosts hosts text "$hosts" "where the old key is taken off, if a login with only $base works"
	form_run Continue rot_pick || {
		term_close "nothing was removed"
		return
	}
	names_of "${HI[@]}"
	pub_read "${K_PUB[$j]}" && ROT_NT=$PT ROT_NB=$PB && pub_read "${K_PUB[$i]}" && ROT_OB=$PB ROT_NC="" && [[ $ROT_OB != "$ROT_NB" ]] || {
		term_close "the public keys could not be read" "$RE"
		return
	}
	if confirm_yes "  Remove the line of ${K_NAME[$i]} on ${#HI[@]} host(s)? [y/N] " && prod_ask "${HI[@]}"; then
		rot_remove "${K_PRIV[$j]}" "${NMA[@]}"
		if [[ -z $ROT_LEFT ]]; then term_close "the old key is off every host — d removes its files" "$GR"; else term_close "left alone on: $ROT_LEFT" "$YE"; fi
	else
		term_close "nothing was removed"
	fi
}

rot_swap() { # old-private-key : name.new takes its name, the old files become name.old-<time> -> ROT_OLD
	local p=$1 a b
	stamp
	ROT_OLD="$p.old-$STAMP"
	gate "rename $p to ${ROT_OLD##*/} and $p.new to ${p##*/}" || return 1
	for a in "" .pub -cert.pub; do
		b="$ROT_OLD$a"
		[[ -e $p$a && ! -e $b ]] && ! mv -- "$p$a" "$b" && return 1
	done
	mv -- "$p.new.pub" "$p.pub" && mv -- "$p.new" "$p" && act_log 0 "$p replaced, the old key is ${ROT_OLD##*/}" && return 0
	# Back to where it was.
	[[ -e $p.pub && ! -e $p.new.pub ]] && mv -- "$p.pub" "$p.new.pub"
	for a in "" .pub -cert.pub; do [[ -e $ROT_OLD$a ]] && mv -- "$ROT_OLD$a" "$p$a"; done
	return 1
}

key_rotate() { # R on KEYS
	local i=$GI p=${K_PRIV[$GI]} n=${K_NAME[$GI]} hosts t h bad="" skip=""
	local -a args=() good=()
	[[ -n $p && -n ${K_PUB[$i]} ]] || {
		toast "R needs a key pair: the private key and its .pub" "$YE"
		return
	}
	if [[ $n =~ \.old-[0-9]{8}-[0-9]{6}$ ]]; then
		rot_finish
		return
	fi
	hosts="${K_ALL[$i]} ${K_MAY[$i]}"
	trim_to hosts "$hosts"
	[[ -n $hosts && $n != *.new ]] || {
		toast "no host of the config uses $n" "$YE"
		return
	}
	term_open "Replace a key — $n"
	form_new
	form_add hosts hosts text "$hosts" "every host of the config that uses it, or may use it by default"
	form_add t type pick "" "" "ed25519|ecdsa 521|rsa 4096"
	form_note "1. a new key is made beside the old one and added on each host, next to the old line"
	form_note "2. a login with only the new key is tried on each host"
	form_note "3. the new key takes the name $n here"
	form_note "4. the old line is removed on the hosts where step 2 worked"
	form_note "Git hosts, other machines and accounts that are not in the config are not known here: give them the new key yourself before step 3."
	form_run Continue rot_pick || {
		term_close "nothing was changed"
		return
	}
	names_of "${HI[@]}"
	printf '  key    %s\n  hosts  %s\n\n' "$p" "$NMS"
	if ! { confirm_yes "  Make the new key and add it to ${#HI[@]} host(s)? [y/N] " && prod_ask "${HI[@]}" && gate "replace $n on $NMS"; }; then
		term_close "nothing was changed"
		return
	fi
	if [[ -f $p.new && -f $p.new.pub ]]; then
		printf '  %s%s.new is there from an earlier start: it is used.%s\n\n' "$DI" "$n" "$R"
	elif [[ -e $p.new || -e $p.new.pub ]]; then
		printf '  %sHalf of %s.new is there. Remove it first.%s\n' "$YE" "$n" "$R"
		term_close "nothing was changed" "$YE"
		return
	else
		case $t in ecdsa*) args=(-t ecdsa -b 521) ;; rsa*) args=(-t rsa -b 4096) ;; *) args=(-t ed25519) ;; esac
		printf '  %sssh-keygen asks for a passphrase next. With one, the new key is loaded into the agent for the login tests.%s\n\n' "$DI" "$R"
		run_shown ssh-keygen "${args[@]}" -a 100 -C "${K_CMT[$i]:-$n}" -f "$p.new" || {
			term_close "the new key was not made" "$RE"
			return
		}
	fi
	key_pass "$p.new"
	if [[ $KP != no ]]; then
		if [[ $AGENT == none ]] || ! run_shown ssh-add "$p.new"; then
			printf '  %sA key with a passphrase can only be tested through the agent: start one (a on AGENT), then R again.%s\n' "$YE" "$R"
			term_close "$n.new is made, nothing else was changed" "$YE"
			return
		fi
	fi
	pub_read "$p.new.pub" && ROT_NT=$PT ROT_NB=$PB && pub_read "${K_PUB[$i]}" && ROT_OB=$PB && [[ $ROT_OB != "$ROT_NB" ]] || {
		term_close "the public keys could not be read" "$RE"
		return
	}
	ROT_NC=${K_CMT[$i]//[^A-Za-z0-9@._-]/-}
	for h in "${NMA[@]}"; do
		act_status "$h…"
		rot_remote add "$h" ""
		case $RO in
		none)
			rot_line d "$h" "skipped: $RM"
			skip+="${skip:+ }$h"
			continue
			;;
		no)
			rot_line y "$h" "$RM"
			bad+="${bad:+ }$h"
			continue
			;;
		esac
		if only_login "$h" "$p.new"; then
			rot_line g "$h" "$RM; $WM"
			good+=("$h")
		else
			rot_line y "$h" "$RM, but: $WM"
			bad+="${bad:+ }$h"
		fi
	done
	printf '\n'
	if ((! ${#good[@]})); then
		printf '  %sThe new key works nowhere yet, so the old one stays in use. R goes on from here later.%s\n' "$YE" "$R"
		term_close "$n is still in use; $n.new is kept" "$YE"
		return
	fi
	if [[ -n $bad ]]; then
		printf '  %sNot ready: %s. After the change they accept only the old key, kept as %s.old-<time>.%s\n\n' "$YE" "$bad" "$n" "$R"
	fi
	if ! confirm_yes "  Use the new key as $n on this machine from now on? [y/N] "; then
		term_close "$n is still in use; $n.new is kept and R goes on with it" "$YE"
		return
	fi
	rot_swap "$p" || {
		term_close "the files could not be renamed; nothing was removed anywhere" "$RE"
		return
	}
	printf '  %sThe old key is %s now.%s\n\n' "$DI" "${ROT_OLD##*/}" "$R"
	if ! confirm_yes "  Remove the old key from ${#good[@]} host(s) now? (No: later, with R on ${ROT_OLD##*/}) [y/N] "; then
		term_close "$n is new; the hosts still accept the old key too" "$GR"
		return
	fi
	rot_remove "$p" "${good[@]}"
	if [[ -n $ROT_LEFT$bad ]]; then
		term_close "$n is new; the old key is still accepted by: $ROT_LEFT${ROT_LEFT:+ }$bad" "$YE"
	else
		term_close "$n is new everywhere${skip:+ (not used on: $skip)}" "$GR"
	fi
}

# --- Tunnels that come back by themselves (A) ---------------------------------------------
# One entry per saved tunnel, for the user's own service manager; the file holds a
# mark, and one without it is never touched. BK says which manager it is.
BOOT_MARK="made by the ssh tool of CLI Toolbox"
boot_kind() { # -> BK: systemd | launchd | schtasks
	case ${OSTYPE:-} in
	msys* | cygwin* | win32*) BK=schtasks ;;
	darwin*) BK=launchd ;;
	*) BK=systemd ;;
	esac
}

boot_name() { # tunnel -> BN (unit / label / task), BF (its file, "" for a task) ; 1 = no such name can be used
	[[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ ]] || return 1
	boot_kind
	case $BK in
	systemd) BN="cli-toolbox-tunnel-$1.service" BF="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$BN" ;;
	launchd) BN="com.cli-toolbox.tunnel.$1" BF="$HOME/Library/LaunchAgents/$BN.plist" ;;
	*) BN="cli-toolbox-tunnel-$1" BF="" ;;
	esac
}

scan_boot() { # scratch-prefix : ask the manager once, beside the other slow probes of the scan
	local n
	boot_kind
	[[ -r $TUN_FILE ]] || return 0
	case $BK in
	systemd)
		for n in "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/"cli-toolbox-tunnel-*.service; do
			[[ -f $n ]] || continue
			systemctl --user show -p Id -p ActiveState -p MainPID 'cli-toolbox-tunnel-*.service' >"$1.boot" 2>/dev/null &
			return 0
		done
		;;
	launchd)
		for n in "$HOME/Library/LaunchAgents/"com.cli-toolbox.tunnel.*.plist; do
			[[ -f $n ]] || continue
			launchctl list >"$1.boot" 2>/dev/null &
			return 0
		done
		;;
	*)
		while IFS='|' read -r n _; do
			boot_name "$n" || continue
			MSYS_NO_PATHCONV=1 schtasks.exe /Query /TN "$BN" /FO CSV /NH >"$1.boot.$n" 2>/dev/null &
		done <"$TUN_FILE"
		;;
	esac
	return 0
}

boot_state() { # tunnel scratch-prefix -> BST: on (runs) | off | "" (no entry), BPID
	local l id="" act="" pid=""
	BST="" BPID=""
	boot_name "$1" || return 0
	case $BK in
	schtasks)
		l=""
		[[ -r $2.boot.$1 ]] && IFS= read -r l <"$2.boot.$1"
		[[ -n ${l//[[:space:]]/} ]] || return 0
		BST=off
		[[ $l == *'"Running"'* ]] && BST=on # the word is translated on other Windows languages
		return 0
		;;
	*) [[ -f $BF ]] || return 0 ;;
	esac
	BST=off
	[[ -r $2.boot ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do
		if [[ $BK == launchd ]]; then # pid<TAB>status<TAB>label
			[[ ${l##*$'\t'} == "$BN" && ${l%%$'\t'*} =~ ^[0-9]+$ ]] && BST=on BPID=${l%%$'\t'*}
			continue
		fi
		case $l in
		MainPID=*) pid=${l#*=} ;;
		Id=*) id=${l#*=} ;;
		ActiveState=*) act=${l#*=} ;;
		"") id="" act="" pid="" ;;
		esac
		[[ $id == "$BN" && $act == active && ${pid:-0} != 0 ]] && BST=on BPID=$pid
	done <"$2.boot"
	return 0
}

boot_argv() { # kind spec host -> BA: the program and its arguments
	local p
	BA=()
	p=$(type -P ssh) || return 1
	# autossh restarts ssh by itself; without it the manager does.
	if [[ $BK != schtasks ]] && type -P autossh >/dev/null; then BA=("$(type -P autossh)" -M 0); else BA=("$p"); fi
	BA+=(${SSH_F[@]+"${SSH_F[@]}"} -N -T -o BatchMode=yes -o StrictHostKeyChecking=yes -o ExitOnForwardFailure=yes
		-o ServerAliveInterval=30 -o ServerAliveCountMax=3 -o ForwardAgent=no -o ForwardX11=no
		-o ControlMaster=no -o ControlPath=none "-$1" "$2" -- "$3")
}

xml_to() { # var text
	local s=$2 a='&'
	s=${s//"$a"/"${a}amp;"}
	s=${s//</"${a}lt;"}
	s=${s//>/"${a}gt;"}
	s=${s//\"/"${a}quot;"}
	printf -v "$1" '%s' "$s"
}

boot_text() { # tunnel spec host ; BA -> BT, the unit, agent or task
	local w q line="" nl=$'\n' d='$' wq='\"'
	case $BK in
	systemd)
		for w in "${BA[@]}"; do
			if [[ $w == *[!A-Za-z0-9_./:=@,+-]* ]]; then
				q=${w//\\/\\\\}
				q=${q//\"/$wq}
				q=${q//%/%%}
				w="\"${q//"$d"/"$d$d"}\""
			fi
			line+="${line:+ }$w"
		done
		BT="# $BOOT_MARK: $2 through $3
[Unit]
Description=SSH tunnel $1
StartLimitIntervalSec=0

[Service]
Environment=AUTOSSH_GATETIME=0
ExecStart=$line
Restart=always
RestartSec=10

[Install]
WantedBy=default.target"
		;;
	launchd)
		for w in "${BA[@]}"; do
			xml_to q "$w"
			line+="		<string>$q</string>$nl"
		done
		BT="<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">
<!-- $BOOT_MARK -->
<plist version=\"1.0\">
<dict>
	<key>Label</key>
	<string>$BN</string>
	<key>ProgramArguments</key>
	<array>
${line}	</array>
	<key>EnvironmentVariables</key>
	<dict>
		<key>AUTOSSH_GATETIME</key>
		<string>0</string>
	</dict>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<true/>
	<key>ThrottleInterval</key>
	<integer>30</integer>
</dict>
</plist>"
		;;
	*)
		# conhost --headless: no console window. Task Scheduler does not restart a
		# program that ended, so the trigger repeats and is ignored while it runs.
		q=$(cygpath -w "${BA[0]}") || return 1
		line="--headless \"$q\""
		for w in "${BA[@]:1}"; do
			[[ $w == *\"* ]] && return 1
			if [[ $w == *" "* ]]; then line+=" \"$w\""; else line+=" $w"; fi
		done
		xml_to line "$line"
		xml_to w "$BOOT_MARK: $2 through $3"
		xml_to q "${USERDOMAIN:-$HOSTNAME}\\${USERNAME:-}"
		BT="<?xml version=\"1.0\" encoding=\"US-ASCII\"?>
<Task version=\"1.2\" xmlns=\"http://schemas.microsoft.com/windows/2004/02/mit/task\">
<RegistrationInfo><Description>$w</Description></RegistrationInfo>
<Triggers><LogonTrigger>
<Repetition><Interval>PT5M</Interval><StopAtDurationEnd>false</StopAtDurationEnd></Repetition>
<Enabled>true</Enabled><UserId>$q</UserId>
</LogonTrigger></Triggers>
<Principals><Principal id=\"Author\"><UserId>$q</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
<Settings>
<MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
<DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
<StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
<StartWhenAvailable>true</StartWhenAvailable>
<ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
</Settings>
<Actions Context=\"Author\"><Exec><Command>conhost.exe</Command><Arguments>$line</Arguments></Exec></Actions>
</Task>"
		local LC_ALL=C
		[[ $BT != *[!$'\t\n'\ -~]* ]] || return 1 # schtasks reads other letters wrong
		;;
	esac
}

boot_ctl() { # start|stop tunnel -> BC, the command for its manager
	boot_name "$2" || return 1
	case $BK in
	systemd) BC=(systemctl --user "$1" "$BN") ;;
	launchd)
		BC=(launchctl bootstrap "gui/$UID" "$BF")
		[[ $1 == stop ]] && BC=(launchctl bootout "gui/$UID/$BN")
		;;
	*)
		BC=(schtasks_x /Run /TN "$BN")
		[[ $1 == stop ]] && BC=(schtasks_x /End /TN "$BN")
		;;
	esac
	return 0
}

boot_put() { # BT -> the entry, and start it ; RC
	local tmp
	if [[ $BK == schtasks ]]; then
		bg_dir || return 1
		tmp="$BG_DIR/task.xml"
		printf '%s\n' "$BT" >"$tmp"
		run_shown schtasks_x /Create /F /TN "$BN" /XML "$tmp" && run_shown schtasks_x /Run /TN "$BN"
		return
	fi
	gate "write $BF" || return 1
	tmp="$BF.tmp.$$"
	mkdir -p -- "${BF%/*}" && printf '%s\n' "$BT" >"$tmp" && chmod 600 "$tmp" && mv -f -- "$tmp" "$BF" || {
		rm -f -- "$tmp"
		act_log 1 "write $BF"
		return 1
	}
	act_log 0 "write $BF"
	if [[ $BK == systemd ]]; then
		run_shown systemctl --user daemon-reload && run_shown systemctl --user enable --now "$BN"
	else
		run_shown launchctl bootstrap "gui/$UID" "$BF"
	fi
}

schtasks_x() { # the last argument may be a file
	local -a a=("$@")
	[[ $1 == /Create ]] && a[$#-1]=$(cygpath -w "${a[$#-1]}")
	MSYS_NO_PATHCONV=1 schtasks.exe "${a[@]}"
}

boot_ours() { # 0 = the file is not there, or holds the mark
	local l
	[[ -n $BF && (-e $BF || -L $BF) ]] || return 0
	[[ ! -L $BF ]] && while IFS= read -r l; do [[ $l == *"$BOOT_MARK"* ]] && return 0; done <"$BF"
	printf '  %s%s was not written by this tool: it is left alone.%s\n' "$YE" "$BF" "$R"
	return 1
}

boot_drop() { # tunnel : stop it and take the entry away
	boot_name "$1" || return 1
	boot_ours || return 1
	if [[ $BK == schtasks ]]; then
		run_shown schtasks_x /End /TN "$BN"
		run_shown schtasks_x /Delete /F /TN "$BN"
		return
	fi
	if [[ $BK == systemd ]]; then
		run_shown systemctl --user disable --now "$BN" || return 1
	else
		run_shown launchctl bootout "gui/$UID/$BN" # fails when it does not run: the file goes anyway
	fi
	gate "remove $BF" || return 1
	rm -f -- "$BF" || return 1
	act_log 0 "remove $BF"
	[[ $BK == systemd ]] && run_shown systemctl --user daemon-reload
	return 0
}

boot_on() { # tunnel-index ; 0 done, 1 not
	local i=$1 t=${T_NAME[$1]} k w a
	if ! boot_name "$t" || [[ ${T_HOST[$i]} == -* ]]; then
		printf '  %sThis tunnel has a name that cannot be used for a service.%s\n' "$YE" "$R"
		return 1
	fi
	boot_ours || return 1
	if [[ $BK == systemd ]] && ! systemctl --user show-environment >/dev/null 2>&1; then
		printf '  %sNo systemd user session answers here (systemctl --user), so nothing can start it.%s\n' "$YE" "$R"
		return 1
	fi
	boot_argv "${T_KIND[$i]}" "${T_SPEC[$i]}" "${T_HOST[$i]}" && boot_text "$t" "${T_SPEC[$i]}" "${T_HOST[$i]}" || {
		printf '  %sssh was not found, or a name has characters that cannot be used here.%s\n' "$YE" "$R"
		return 1
	}
	printf '  %s%s%s\n\n' "$B" "${BF:-Task Scheduler: $BN}" "$R"
	while IFS= read -r w; do printf '  %s%s%s\n' "$DI" "$w" "$R"; done <<<"$BT"
	printf '\n'
	# It can ask nothing: the login must work without a passphrase or a password.
	IFS='|' read -r _ _ k w <<<"$(SSH_AUTH_SOCK='' test_one "${T_HOST[$i]}")"
	if [[ $k != ok ]]; then
		printf '  %sA login without the agent does not work now: %s%s\n' "$YE" "$w" "$R"
		printf '  %sThe tunnel needs a key without a passphrase and a host key you accepted; it tries again every few seconds until then.%s\n\n' "$YE" "$R"
	fi
	confirm_yes "  Install it and start the tunnel? (A takes it away again) [y/N] " || return 1
	[[ ${T_ALIVE[$i]} == alive && -z ${T_BOOT[$i]} && -z $GATE ]] && tun_down "$t" "${T_HOST[$i]}"
	boot_put || return 1
	[[ $BK == systemd ]] || return 0
	a=${USER:-$(id -un)}
	[[ -e /var/lib/systemd/linger/$a ]] && return 0
	printf '  %sIt starts when you log in and ends with your last session. To run from boot on, systemd must keep your services (linger).%s\n' "$DI" "$R"
	confirm_extra "  Allow that now (loginctl enable-linger $a)? [y/N] " && run_shown as_root loginctl enable-linger "$a"
	return 0
}

tun_boot() { # A on TUNNELS
	local i=$GI t=${T_NAME[$GI]}
	[[ ${T_SRC[$i]} == saved ]] || {
		toast "A works on saved tunnels — i makes one" "$YE"
		return
	}
	if [[ -n ${T_BOOT[$i]} ]]; then
		term_open "Automatic start off — $t"
		if confirm_yes "  Stop $t and take its entry away? [y/N] " && boot_drop "$t"; then
			term_close "$t no longer starts by itself" "$GR"
		else
			term_close "$t unchanged" "$YE"
		fi
		return
	fi
	term_open "Automatic start — $t"
	if boot_on "$i"; then
		term_close "$t starts by itself now" "$GR"
	else
		term_close "$t unchanged" "$YE"
	fi
}

# --- Dispatch -------------------------------------------------------------------------
need_ssh() {
	[[ $SSHOK == ok ]] && return 0
	toast "ssh not found — install OpenSSH, then press r" "$RE"
	return 1
}

pre() { # 0 when an action may start (ssh there, no quick action running)
	need_ssh || return 1
	action_busy && return 1
	return 0
}

do_new() {
	pre || return
	case $SHEET in
	0) host_new ;;
	1) key_new ;;
	2) agent_addall ;;
	3) known_add ;;
	4) tun_new ;;
	esac
}

do_edit() {
	pre || return
	sel_gi || return
	case $SHEET in
	0) host_edit ;;
	1) key_comment ;;
	*) not_here e "edit works on hosts (block) and keys (comment)" ;;
	esac
}

do_remove() {
	pre || return
	sel_gi || return
	case $SHEET in
	0) host_remove ;;
	1) key_trash ;;
	2) if ((G_ON[GI])); then agent_toggle; else toast "not in the agent" "$YE"; fi ;;
	3) known_remove ;;
	4) tun_remove ;;
	esac
}

do_copy() {
	pre || return
	((SHEET == 0)) || {
		not_here C "copy works on hosts"
		return
	}
	sel_gi && host_dup
}

do_rename() {
	pre || return
	sel_gi || return
	case $SHEET in
	0) host_rename ;;
	1) key_rename ;;
	*) not_here n "rename works on hosts and keys" ;;
	esac
}

do_view() {
	pre || return
	if ((SHEET == 2)); then
		term_open "Agent identities"
		page ssh-add -L
		term_close
		return
	fi
	sel_gi || return
	case $SHEET in
	0)
		term_open "View — ${H_ALIAS[$GI]}"
		page show_host "$GI"
		;;
	1)
		term_open "Key — ${K_NAME[$GI]}"
		page key_view "$GI"
		;;
	3)
		term_open "Known host — line ${N_LINE[$GI]}"
		page known_view "$GI"
		;;
	4)
		term_open "Tunnel — ${T_NAME[$GI]}"
		page tun_view "$GI"
		;;
	esac
	term_close
}

do_yank() {
	local text what
	pre || return
	sel_gi || return
	case $SHEET in
	0)
		text="ssh ${H_ALIAS[$GI]%% *}"
		what="\"$text\""
		;;
	1)
		[[ -n ${K_PUB[$GI]} ]] || {
			toast "no public key file — Enter rebuilds it" "$YE"
			return
		}
		IFS= read -r text <"${K_PUB[$GI]}"
		text=${text%$'\r'}
		what="${K_NAME[$GI]%.pub}.pub"
		;;
	*)
		not_here y "copy works on hosts (command) and keys (public key)"
		return
		;;
	esac
	busy_note "copying $what…"
	if ut_clip "$text"; then toast "✔ $what copied to the $UT_CLIPW" "$GR"; else toast "no clipboard tool found" "$YE"; fi
}

do_test() {
	pre || return
	sel_gi || return
	case $SHEET in
	0)
		if ((NMARK)); then
			hosts_marked T && names_of "${HI[@]}" && start_test "${NMA[@]}"
			return
		fi
		if ((H_WILD[GI])); then toast "T tests a host, not a pattern" "$YE"; else start_test "${H_ALIAS[$GI]%% *}"; fi
		;;
	4) tun_test ;;
	*) not_here T "test works on hosts and tunnels" ;;
	esac
}

do_testall() {
	local i
	local -a al=()
	pre || return
	if ((SHEET == 1)); then
		sel_gi && key_rotate
		return
	fi
	((SHEET == 0)) || {
		not_here R "tests all HOSTS, or replaces a key on KEYS"
		return
	}
	for ((i = 0; i < ${#H_ALIAS[@]}; i++)); do ((H_WILD[i])) || al+=("${H_ALIAS[$i]%% *}"); done
	((${#al[@]})) || {
		toast "no hosts to test" "$YE"
		return
	}
	start_test "${al[@]}"
}

do_copyid() {
	pre || return
	((SHEET == 0)) || {
		not_here K "copy a key works on the HOSTS sheet"
		return
	}
	sel_gi && host_copyid
}

do_passphrase() {
	pre || return
	((SHEET == 1)) || {
		not_here P "passphrase works on the KEYS sheet"
		return
	}
	sel_gi && key_passphrase
}

do_perms() {
	pre || return
	((SHEET <= 1)) || {
		not_here x "fix permissions works on hosts and keys"
		return
	}
	fix_perms
}

toggle_mark() { # Space
	((SHEET == 0)) || {
		not_here Space "marking works on the HOSTS sheet"
		return
	}
	sel_gi || return
	item_key 0 "$GI"
	[[ -n $IK ]] || {
		toast "a pattern cannot be marked" "$YE"
		return
	}
	if [[ $MARKS == *" $IK "* ]]; then MARKS=${MARKS/ $IK / }; else MARKS+="$IK "; fi
	move_sel 1
	build_list
}

mark_all() { # a on HOSTS : every shown host, or none when all are marked
	local k all=1 add=""
	for ((k = 0; k < COUNT; k++)); do
		item_key 0 "${F_IDX[$k]}"
		[[ -z $IK || $MARKS == *" $IK "* ]] && continue
		all=0
		add+="$IK "
	done
	if ((all)); then MARKS=" "; else MARKS+=$add; fi
	build_list
}

do_many() { # X F t : on the marked hosts, or the selected one
	pre || return
	hosts_marked "$1" || return
	case $1 in
	X) host_run ;;
	t) host_tags ;;
	F)
		names_of "${HI[@]}"
		MARKS=" "
		build_list
		start_facts "${NMA[@]}"
		;;
	esac
}

do_files() {
	pre || return
	((SHEET == 0)) || {
		not_here f "copying files works on the HOSTS sheet"
		return
	}
	sel_gi || return
	if ((H_WILD[GI])); then toast "f needs a host, not a pattern" "$YE"; else host_files; fi
}

do_sign() {
	pre || return
	((SHEET == 1)) || {
		not_here S "signing works on the KEYS sheet"
		return
	}
	sel_gi && key_sign
}

do_audit() {
	pre || return
	term_open "Audit"
	page audit_show
	term_close
}

do_agent_a() {
	pre || return
	if ((SHEET == 0)); then
		mark_all
		return
	fi
	((SHEET == 2)) || {
		not_here a "a works on HOSTS (mark all) and AGENT"
		return
	}
	agent_addall
}

do_agent_clear() {
	pre || return
	((SHEET == 2)) || {
		not_here c "clear works on the AGENT sheet"
		return
	}
	agent_clear
}

do_autostart() {
	pre || return
	if ((SHEET == 4)); then
		sel_gi && tun_boot
		return
	fi
	((SHEET == 2)) || {
		not_here A "autostart works on AGENT and TUNNELS"
		return
	}
	agent_autostart
}

do_hash() {
	pre || return
	((SHEET == 3)) || {
		not_here H "hash works on the KNOWN sheet"
		return
	}
	[[ -r $KNOWN_FILE ]] || {
		toast "no known_hosts file yet" "$YE"
		return
	}
	known_hash
}

activate() { # Enter / o / second click
	if [[ $SSHOK != ok ]]; then
		start_scan
		return
	fi
	action_busy && return
	if ! sel_gi; then
		case $SHEET in
		2) [[ $AGENT == none ]] && agent_start || start_scan "refreshed" ;;
		*) do_new ;;
		esac
		return
	fi
	case $SHEET in
	0) if ((H_WILD[GI])); then do_view; else host_connect; fi ;;
	1) if [[ ${K_STATE[$GI]} == orphan ]]; then key_makepub; else do_view; fi ;;
	2) agent_toggle ;;
	3) do_view ;;
	4) tun_toggle ;;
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
	KEY:i) do_new ;;
	KEY:e) do_edit ;;
	KEY:d) do_remove ;;
	KEY:C) do_copy ;;
	KEY:n) do_rename ;;
	KEY:v) do_view ;;
	KEY:y) do_yank ;;
	KEY:T) do_test ;;
	KEY:R) do_testall ;;
	KEY:K) do_copyid ;;
	KEY:P) do_passphrase ;;
	KEY:x) do_perms ;;
	KEY:a) do_agent_a ;;
	KEY:c) do_agent_clear ;;
	KEY:A) do_autostart ;;
	KEY:H) do_hash ;;
	"KEY: ") toggle_mark ;;
	KEY:X) do_many X ;;
	KEY:F) do_many F ;;
	KEY:t) do_many t ;;
	KEY:f) do_files ;;
	KEY:S) do_sign ;;
	KEY:V) do_audit ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Non-interactive tables (work without lib/tui.sh) ---------------------------
print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'ssh: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	js_open ssh
	js_val client "$SSHOK" ssh_version "$SSH_VER" folder "$SSH_DIR" agent "$AGENT" config_error "$CFG_ERR"
	if [[ $SSHOK != ok ]]; then
		js_close
		return 1
	fi
	js_table hosts
	for ((i = 0; i < ${#H_ALIAS[@]}; i++)); do
		js_row alias "${H_ALIAS[$i]}" address "${H_HN[$i]}" user "${H_USER[$i]}" port# "${H_PORT[$i]}" jump "${H_JUMP[$i]}" tags "${H_TAGS[$i]}" fleet_tags "${H_FTAGS[$i]}"
	done
	js_table keys
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		key_age "$i"
		js_row name "${K_NAME[$i]}" type "${K_TYPE[$i]}" bits# "${K_BITS[$i]}" passphrase "${K_PASS[$i]}" fingerprint "${K_FP[$i]}" \
			age_days# "${KA%d}" hosts "${K_ALL[$i]}"
	done
	js_table certificates
	for ((i = 0; i < ${#C_NAME[@]}; i++)); do
		js_row name "${C_NAME[$i]}" kind "${C_KIND[$i]}" identity "${C_ID[$i]}" serial "${C_SERIAL[$i]}" principals "${C_WHO[$i]}" \
			valid_from "${C_FROM[$i]}" valid_to "${C_TO[$i]}" days_left# "${C_DAYS[$i]}" state "${C_ST[$i]}" ca "${C_CA[$i]}"
	done
	js_table agent_keys
	for ((i = 0; i < ${#A_FP[@]}; i++)); do
		js_row type "${A_TYPE[$i]}" fingerprint "${A_FP[$i]}" comment "${A_CMT[$i]}"
	done
	js_table tunnels
	for ((i = 0; i < ${#T_NAME[@]}; i++)); do
		js_row name "${T_NAME[$i]}" kind "${T_KIND[$i]}" forward "${T_SPEC[$i]}" host "${T_HOST[$i]}" state "${T_ALIVE[$i]}" starts_itself? "${T_BOOT[$i]:-0}"
	done
	js_table facts
	for ((i = 0; i < ${#FX_A[@]}; i++)); do
		js_row host "${FX_A[$i]}" asked_at# "${FX_T[$i]}" system "${FX_OS[$i]}" kernel "${FX_KRN[$i]}" uptime_s# "${FX_UP[$i]}" load "${FX_LOAD[$i]}" \
			cpus# "${FX_CPU[$i]}" memory_kb# "${FX_MT[$i]}" available_kb# "${FX_MA[$i]}" disk_kb# "${FX_DT[$i]}" disk_used# "${FX_DP[$i]}"
	done
	js_table findings
	for ((i = 0; i < ${#AU_L[@]}; i++)); do js_row level "${AU_L[$i]}" name "${AU_N[$i]}" text "${AU_T[$i]}"; done
	js_close
}

cli_verb() { # verb args... (act_cli, lib/tui.sh)
	local v=$1 n=$2 i st msg rc
	scan_apply <<EOF
$(scan_job)
EOF
	case $v in
	boot-on | boot-off)
		SHEET=4
		build_list
		for ((i = 0; i < ${#T_NAME[@]}; i++)); do [[ ${T_NAME[$i]} == "$n" && ${T_SRC[$i]} == saved ]] && break; done
		if ((i == ${#T_NAME[@]})) || ! cli_sel "$i"; then
			cli_bad "no saved tunnel named \"$n\" (see --list)"
			return
		fi
		if [[ $v == boot-on && -n ${T_BOOT[$i]} ]]; then
			cli_same "$n starts by itself already"
		elif [[ $v == boot-off && -z ${T_BOOT[$i]} ]]; then
			cli_same "$n does not start by itself"
		else
			GI=$i
			tun_boot
			[[ $TOASTC == "$GR" ]] || cli_done 1
		fi
		return
		;;
	esac
	if ! hosts_named "$n"; then
		cli_bad "no host named \"$HBAD\" in the ssh config (see --list)"
		return
	fi
	case $v in test | send | fetch) ((${#HI[@]} == 1)) || {
		cli_bad "$v works on one host"
		return
	} ;; esac
	names_of "${HI[@]}"
	case $v in
	test)
		IFS='|' read -r _ _ st msg <<<"$(test_one "$n")"
		if [[ $st == ok ]]; then
			toast "✔ $n: $msg" "$GR"
			cli_done 0
		else
			toast "✖ $n: $msg" "$RE"
			cli_done 1
		fi
		;;
	run) run_go "$3" "${HI[@]}" ;;
	tag)
		tags_write "$3" "${HI[@]}"
		rc=$?
		case $rc in 0) cli_done 0 ;; 2) cli_same "the tags are already like that" ;; *) ((CLI_REF || GATE_HIT)) || cli_done 1 ;; esac
		;;
	facts)
		facts_take <<EOF
$(facts_job "${NMA[@]}")
EOF
		for n in "${NMA[@]}"; do
			reach_of "$n"
			for ((i = 0; i < ${#FX_A[@]}; i++)); do [[ ${FX_A[$i]} == "$n" ]] && break; done
			if [[ $RS != ok || $i -eq ${#FX_A[@]} ]]; then
				printf '  %-20s %s\n' "$n" "$RM"
				continue
			fi
			span_of "${FX_UP[$i]:-0}"
			printf '  %-20s %s · %s · up %s · load %s on %s CPU(s) · disk / %s%%\n' "$n" "${FX_OS[$i]:-?}" "${FX_KRN[$i]:-?}" \
				"$SPN" "${FX_LOAD[$i]:-?}" "${FX_CPU[$i]:-?}" "${FX_DP[$i]:-?}"
		done
		if ((FN && FOK == FN)); then cli_done 0; else cli_done 1; fi
		;;
	send | fetch)
		if [[ $v == send ]]; then xfer_send "${HI[0]}" "$3" "${4:-~}"; else xfer_fetch "${HI[0]}" "$3" "${4:-$PWD}"; fi
		rc=$?
		((rc == 0 || CLI_REF || CLI_RAN)) || cli_done "$rc"
		;;
	esac
}

print_plain() {
	local i n
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "SSH MANAGER" "$TOOLBOX_VERSION"
	if [[ $SSHOK != ok ]]; then
		printf '  ssh not found on PATH\n\n'
		return 1
	fi
	printf '  %s · %s · agent %s\n' "${SSH_VER:-ssh}" "$SSH_DIR" "${AGENT:-none}"
	[[ -n $CFG_ERR ]] && printf '  config error: %s\n' "$CFG_ERR"

	printf '\n  HOSTS (%s)\n' "${#H_ALIAS[@]}"
	printf '  %-24s %-34s %-6s %s\n' ALIAS ADDRESS PORT VIA
	for ((i = 0; i < ${#H_ALIAS[@]}; i++)); do
		n=${H_ALIAS[$i]}
		((${#n} > 24)) && n="${n:0:23}~"
		printf '  %-24s %-34s %-6s %s\n' "$n" "${H_USER[$i]:+${H_USER[$i]}@}${H_HN[$i]:--}" "${H_PORT[$i]:--}" "${H_JUMP[$i]:--}"
	done

	printf '\n  KEYS (%s)\n' "${#K_NAME[@]}"
	printf '  %-24s %-9s %-6s %-10s %s\n' NAME TYPE BITS PASSPHRASE FINGERPRINT
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		printf '  %-24s %-9s %-6s %-10s %s\n' "${K_NAME[$i]}" "${K_TYPE[$i]:--}" "${K_BITS[$i]:--}" \
			"${K_PASS[$i]}" "${K_FP[$i]:--}"
	done

	if ((${#C_NAME[@]})); then
		printf '\n  CERTIFICATES (%s)\n' "${#C_NAME[@]}"
		printf '  %-24s %-5s %-8s %-20s %s\n' NAME FOR STATE "VALID UNTIL" NAMES
		for ((i = 0; i < ${#C_NAME[@]}; i++)); do
			printf '  %-24s %-5s %-8s %-20s %s\n' "${C_NAME[$i]}" "${C_KIND[$i]}" "${C_ST[$i]}" "${C_TO[$i]}" "${C_WHO[$i]}"
		done
	fi

	printf '\n  AGENT (%s)\n' "${AGENT:-none}"
	for ((i = 0; i < ${#A_FP[@]}; i++)); do
		printf '  %-6s %-50s %s\n' "${A_TYPE[$i]}" "${A_FP[$i]}" "${A_CMT[$i]}"
	done

	printf '\n  KNOWN HOSTS (%s lines in %s)\n' "${#N_LINE[@]}" "$KNOWN_FILE"
	n=0
	for ((i = 0; i < ${#N_FLAG[@]}; i++)); do [[ ${N_FLAG[$i]} == changed ]] && n=$((n + 1)); done
	((n)) && printf '  %s line(s) disagree with another key for the same host\n' "$n"

	printf '\n  TUNNELS (%s)\n' "${#T_NAME[@]}"
	for ((i = 0; i < ${#T_NAME[@]}; i++)); do
		printf '  %-20s %-4s %-30s %-16s %s\n' "${T_NAME[$i]}" "${T_KIND[$i]}" "${T_SPEC[$i]}" "${T_HOST[$i]}" "${T_ALIVE[$i]}"
	done
	printf '\n  %s\n\n' "Run ./cli.sh ssh in a terminal for the interactive UI."
	return 0
}

usage() { # header lines 5-27 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 27)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	if declare -F cli_help >/dev/null; then cli_help; fi
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'ssh: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'ssh: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'ssh: ./cli.sh ssh --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="SSH MANAGER"
	TUI_DWG="SSH-005"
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
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
			act_cli ssh "$@"
			exit $?
		fi
		printf 'ssh: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
