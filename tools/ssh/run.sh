#!/usr/bin/env bash
# ============================================================================
#  SSH MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Hosts in ~/.ssh/config, key pairs, the agent, known hosts and tunnels.
#  Sheets 01 hosts  02 keys  03 agent  04 known hosts  05 tunnels
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–5  a sheet
#         Enter  connect · view key · agent add/remove · tunnel start/stop
#         i new (host / key / known host / tunnel)  e edit  d remove
#         C duplicate host  n rename  v view (ssh -G)  y copy to clipboard
#         T test host / tunnel  R test all hosts  K copy a key to the host
#         P passphrase  x fix permissions  a start agent / add all  c clear
#         A agent autostart in your shell  H hash known_hosts  r refresh
#         / find  ? help  s settings  q quit (toolbox: q/b back, Q quit all)
#  Mouse  click row = select · click again = Enter · wheel = scroll
#         click a sheet tab = switch
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         -h / --help   this text
#  Env    SSH_TOOL_DIR (default ~/.ssh), SSH_TOOL_TUNNELS (saved tunnels)
#  Edits  keep every other line, back up to <file>.bak-<time>, pass ssh -G
#  Config settings.conf and tunnels.conf next to this script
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
MARKS=" " # no multi-select in this tool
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
H_JUMP=() H_FWD=() H_FA=() H_OPTS=() H_WILD=() H_KIND=() H_IDOK=()
K_NAME=() K_PRIV=() K_PUB=() K_TYPE=() K_BITS=() K_FP=() K_CMT=() K_PASS=()
K_PERM=() K_DATE=() K_STATE=() K_USED=() K_LOADED=()
A_BITS=() A_FP=() A_CMT=() A_TYPE=()
G_NAME=() G_KEY=() G_FP=() G_TYPE=() G_ON=() # agent sheet rows
N_LINE=() N_MARK=() N_HOSTS=() N_TYPE=() N_FLAG=() N_TAIL=()
T_NAME=() T_KIND=() T_SPEC=() T_HOST=() T_ALIVE=() T_PID=() T_SRC=() T_SINCE=()
# derive's cross references for the detail pane: key indexes per host, hosts
# that jump through a host, and known_hosts line counts by state and key type.
H_KEYS=() H_VIA=()
NK_OK=0 NK_HASH=0 NK_DUP=0 NK_BAD=0 NK_CA=0 NK_ED=0 NK_RSA=0 NK_EC=0 NK_OTHER=0
# Reachability results survive rescans (keyed by alias).
RC_A=() RC_S=() RC_M=()

# --- Small helpers (no lib: --list uses them) --------------------------------
on_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}
ssh_x() { ssh ${SSH_F[@]+"${SSH_F[@]}"} "$@"; }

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

# --- Scan (background job; also --list) ---------------------------------------
# Output lines, |-separated (a | inside a value becomes ¦):
#   V|version|config error|agent|win agent|dir perm|config perm
#   H|alias|file|line|end|hostname|user|port|ids|jump|fwd|fwdagent|opts|wild|kind
#   K|name|priv|pub|type|bits|fp|comment|pass|perm|date|state
#   A|bits|fp|comment|type
#   N|line|marker|hosts|type|flag|key tail
#   T|name|kind|spec|host|alive|pid|source|since
B_ALIAS="" B_FILE="" B_LINE=0 B_END=0 B_HN="" B_USER="" B_PORT="" B_ID="" B_JUMP=""
B_FWD="" B_FA="" B_OPTS="" B_WILD=0 B_KIND="" B_N=0
cfg_emit() {
	[[ -n $B_ALIAS ]] || return 0
	[[ $B_KIND == global && $B_N -eq 0 ]] && return 0
	local f
	for f in B_ALIAS B_HN B_USER B_ID B_JUMP B_FWD B_OPTS; do
		printf -v "$f" '%s' "${!f//|/¦}"
	done
	printf 'H|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$B_ALIAS" "$B_FILE" "$B_LINE" "$B_END" \
		"$B_HN" "$B_USER" "$B_PORT" "$B_ID" "$B_JUMP" "$B_FWD" "$B_FA" "$B_OPTS" "$B_WILD" "$B_KIND"
}

cfg_new_block() { # alias kind line
	B_ALIAS=$1 B_KIND=$2 B_LINE=$3 B_END=$3 B_HN="" B_USER="" B_PORT="" B_ID="" B_JUMP=""
	B_FWD="" B_FA="" B_OPTS="" B_N=0 B_WILD=0
	case $1 in *[\*\?\!]*) B_WILD=1 ;; esac
	[[ $2 == host ]] || B_WILD=1
}

parse_cfg() { # file depth : H lines for every block, Include files after it
	local f=$1 d=${2:-0} raw line key val n=0 nc=0 g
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
		[[ -z $line || $line == \#* ]] && continue
		key=${line%%[[:space:]=]*}
		val=${line#"$key"}
		val=${val#"${val%%[![:space:]]*}"}
		val=${val#=}
		trim_to val "$val"
		case $key in
		host | match)
			cfg_emit
			if [[ $key == [hH]* ]]; then cfg_new_block "$val" host "$n"; else cfg_new_block "match $val" match "$n"; fi
			B_FILE=$f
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
	local ver="" err="" agent=none wina="" dperm="" cperm="" line f n d rc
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
	printf 'V|%s|%s|%s|%s|%s|%s\n' "$ver" "${err//|/¦}" "$agent" "$wina" "$dperm" "$cperm"

	parse_cfg "$SSH_CFG" 0

	local kl ty bits fp cm pass j PM PD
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
		printf 'K|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${kn[$i]}" "${kp[$i]}" "${kq[$i]}" "$ty" "$bits" "$fp" \
			"${cm//|/¦}" "$pass" "$PM" "$PD" "${ks[$i]}"
	done
	rm -f -- "$d".* 2>/dev/null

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
	local tn tk ts th pid since alive
	if [[ -r $TUN_FILE ]]; then
		while IFS='|' read -r tn tk ts th; do
			tn=${tn%$'\r'} th=${th%$'\r'}
			[[ -z $tn || $tn == \#* ]] && continue
			pid="" since="" alive=dead
			[[ -r $TUN_DIR/$tn.pid ]] && read -r pid since <"$TUN_DIR/$tn.pid"
			[[ -n $pid ]] && kill -0 "$pid" 2>/dev/null && alive=alive
			printf 'T|%s|%s|%s|%s|%s|%s|saved|%s\n' "$tn" "$tk" "$ts" "$th" "$alive" "$pid" "$since"
		done <"$TUN_FILE"
	fi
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
	local tag a b c d e f g h i j k l m n got=0 x y id
	H_ALIAS=() H_FILE=() H_LINE=() H_END=() H_HN=() H_USER=() H_PORT=() H_ID=()
	H_JUMP=() H_FWD=() H_FA=() H_OPTS=() H_WILD=() H_KIND=() H_IDOK=()
	K_NAME=() K_PRIV=() K_PUB=() K_TYPE=() K_BITS=() K_FP=() K_CMT=() K_PASS=()
	K_PERM=() K_DATE=() K_STATE=() K_USED=() K_LOADED=()
	A_BITS=() A_FP=() A_CMT=() A_TYPE=()
	N_LINE=() N_MARK=() N_HOSTS=() N_TYPE=() N_FLAG=() N_TAIL=()
	T_NAME=() T_KIND=() T_SPEC=() T_HOST=() T_ALIVE=() T_PID=() T_SRC=() T_SINCE=()
	SSHOK=ok
	while IFS='|' read -r tag a b c d e f g h i j k l m n; do
		case $tag in
		E) SSHOK=missing got=1 ;;
		V)
			SSH_VER=$a CFG_ERR=$b AGENT=$c WIN_AGENT=$d DIR_PERM=$e CFG_PERM=$f
			got=1
			;;
		H)
			H_ALIAS+=("$a") H_FILE+=("$b") H_LINE+=("$c") H_END+=("$d") H_HN+=("$e")
			H_USER+=("$f") H_PORT+=("$g") H_ID+=("$h") H_JUMP+=("$i") H_FWD+=("$j")
			H_FA+=("$k") H_OPTS+=("$l") H_WILD+=("${m:-0}") H_KIND+=("$n")
			;;
		K)
			K_NAME+=("$a") K_PRIV+=("$b") K_PUB+=("$c") K_TYPE+=("$d") K_BITS+=("$e")
			K_FP+=("$f") K_CMT+=("$g") K_PASS+=("$h") K_PERM+=("$i") K_DATE+=("$j") K_STATE+=("$k")
			;;
		A) A_BITS+=("$a") A_FP+=("$b") A_CMT+=("$c") A_TYPE+=("$d") ;;
		N) N_LINE+=("$a") N_MARK+=("$b") N_HOSTS+=("$c") N_TYPE+=("$d") N_FLAG+=("$e") N_TAIL+=("$f") ;;
		T)
			T_NAME+=("$a") T_KIND+=("$b") T_SPEC+=("$c") T_HOST+=("$d") T_ALIVE+=("$e")
			T_PID+=("$f") T_SRC+=("$g") T_SINCE+=("$h")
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
			hop=${hop#*@}
			hop=${hop%%:*}
			for ((k = 0; k < ${#H_ALIAS[@]}; k++)); do
				((k != j)) && [[ " ${H_ALIAS[$k]} " == *" $hop "* ]] || continue
				H_VIA[k]+="${H_VIA[k]:+ }${H_ALIAS[$j]%% *}"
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
		[[ -r $TPF ]] && read -r pid since <"$TPF"
		[[ -n $pid ]] && kill -0 "$pid" 2>/dev/null && alive=alive
		T_ALIVE+=("$alive") T_PID+=("$pid") T_SRC+=(config) T_SINCE+=("$since")
	done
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

# Reachability: BatchMode (never a prompt), strict host keys (never writes
# known_hosts), a connect timeout and a watchdog for hangs after connecting.
test_one() { # alias -> X|alias|state|message
	local out rc=0 st msg p w=0 f
	f="${TMPDIR:-/tmp}/ssh-test.$$.$RANDOM"
	ssh_x -o BatchMode=yes -o ConnectTimeout=6 -o StrictHostKeyChecking=yes \
		-o UpdateHostKeys=no -o LogLevel=ERROR -T "$1" exit </dev/null >"$f" 2>&1 &
	p=$!
	while kill -0 "$p" 2>/dev/null; do
		((w >= 15)) && {
			kill "$p" 2>/dev/null
			break
		}
		sleep 1
		w=$((w + 1))
	done
	wait "$p" 2>/dev/null
	rc=$?
	out=""
	[[ -r $f ]] && out=$(tr -d '\r' <"$f")
	rm -f -- "$f"
	out=${out%%$'\n'*}
	if ((w >= 15)); then
		st=down msg="no answer within 15 s"
	elif ((rc == 0)); then
		st=ok msg="connected and logged in (key auth)"
	else
		case $out in
		*"Permission denied"*) st=auth msg="server up — key not accepted (K copies a key)" ;;
		*"Host key verification failed"* | *"host key is known"*) st=hostkey msg="host key not in known_hosts (KNOWN sheet: i adds it)" ;;
		*"IDENTIFICATION HAS CHANGED"*) st=changed msg="host key CHANGED — check before trusting it" ;;
		*"Could not resolve"*) st=down msg="name does not resolve" ;;
		*refused*) st=down msg="connection refused" ;;
		*"timed out"* | *Timeout*) st=down msg="connection timed out" ;;
		*) st=down msg=${out:-"failed (code $rc)"} ;;
		esac
	fi
	printf 'X|%s|%s|%s\n' "$1" "$st" "${msg//|/¦}"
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

start_test() { # alias...
	action_busy && return
	if [[ $JOB == scan || $JOB == test ]]; then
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
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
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

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(HOST STATE VIA ADDRESS:36 KEY:20 "JUMP HOST:18" FORWARDS:30) ;;
	1) COLH=(KEY STATE TYPE BITS:5:r CHANGED:16 "USED BY:28" COMMENT:28) ;;
	2) COLH=(KEY AGENT TYPE COMMENT:28 "USED BY:28" FINGERPRINT:24) ;;
	3) COLH=(HOST STATE TYPE LINE:5:r "KEY ENDS WITH:14" MARKER:16) ;;
	4) COLH=(TUNNEL STATE KIND FORWARDS:36 THROUGH:20 PID:7:r SINCE:19) ;;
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
		ROWC=("$a" "${k% }" "${H_JUMP[i]}" "$b")
		;;
	1) ROWC=("${K_BITS[i]}" "${K_DATE[i]}" "${K_USED[i]}" "${K_CMT[i]}") ;;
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
		ROWC=("${T_SPEC[i]}" "${T_HOST[i]}" "$a" "$b")
		;;
	esac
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
				add_row "$i" "${H_ALIAS[$i]}" "$HS" "$HC" "$aux" \
					"${H_ALIAS[$i]} ${H_HN[$i]} ${H_USER[$i]} ${H_JUMP[$i]} $HS"
			done
			;;
		1)
			for ((i = 0; i < ${#K_NAME[@]}; i++)); do
				key_state "$i"
				sk_short "${K_TYPE[$i]}"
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
		first=${hop%%,*}
		first=${first#*@}
		first=${first%%:*}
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
		dl_keys "T|test" "K|copy key" "e|edit" "C|copy" "n|rename" "d|remove" "v|ssh -G" "y|yank"
	fi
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
	[[ -n ${K_PRIV[$i]} ]] && det_field file "${K_PRIV[$i]}"
	[[ -n ${K_PUB[$i]} ]] && det_field public "${K_PUB[$i]}"
	det_sub "used by"
	if ((K_LOADED[i])); then det_field agent "loaded"; else det_field agent "not loaded"; fi
	det_list hosts "${K_USED[$i]}" " "
	det_key_tunnels "$i"
	case $KS in
	weak) DL+=("${YE}RSA under 3072 bits: make a new ed25519 key${R}") ;;
	dsa) DL+=("${RE}DSA keys are no longer accepted by OpenSSH${R}") ;;
	perms) DL+=("${RE}readable by others: ssh refuses it (x fixes)${R}") ;;
	"no .pub") DL+=("${YE}public half missing: Enter rebuilds it${R}") ;;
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
		dl_keys "y|copy pub" "P|passphrase" "e|comment" "n|rename" "x|fix perms" "d|remove"
	fi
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
	cta_mark
	if [[ ${T_ALIVE[$i]} == alive ]]; then
		dl_cta g alive "stop"
		dl_keys "T|test" "v|log" "d|remove"
	else
		dl_cta d stopped "start"
		dl_keys "v|log" "d|remove"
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
	0) KK=("T|test" "i|new" "e|edit" "K|copy key" "d|remove" "R|test all" "C|copy" "n|rename" "v|view" "y|yank") ;;
	1) KK=("i|new" "P|passphrase" "x|fix perms" "d|remove" "y|copy pub" "n|rename" "e|comment" "v|view") ;;
	2) KK=("a|start/add all" "c|clear" "A|autostart" "v|list") ;;
	3) KK=("i|add" "d|remove" "H|hash" "v|view") ;;
	4) KK=("i|new" "d|remove" "T|test" "v|log") ;;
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
	in_ssh_dir)
		shift
		set -- "$@"
		;;
	esac
	SHOWN=""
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
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R} ${DI}·${R} ${B}r${R}          search ${DI}·${R} refresh"
		""
		"${A}hosts${R}          ${B}i${R} new ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}C${R} copy ${DI}·${R} ${B}n${R} rename ${DI}·${R} ${B}d${R} remove"
		"               ${B}T${R} test ${DI}·${R} ${B}R${R} test all ${DI}·${R} ${B}K${R} copy a key there"
		"               ${B}v${R} effective config ${DI}·${R} ${B}y${R} copy the ssh command"
		"${A}keys${R}           ${B}i${R} generate ${DI}·${R} ${B}P${R} passphrase ${DI}·${R} ${B}e${R} comment"
		"               ${B}n${R} rename ${DI}·${R} ${B}x${R} fix perms ${DI}·${R} ${B}y${R} copy pub ${DI}·${R} ${B}d${R} trash"
		"${A}agent${R}          ${B}Enter${R} add/remove ${DI}·${R} ${B}a${R} start / add all ${DI}·${R} ${B}c${R} clear"
		"               ${B}A${R} autostart in your shell profile"
		"${A}known hosts${R}    ${B}i${R} add (keyscan) ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}H${R} hash all"
		"${A}tunnels${R}        ${B}i${R} new -L/-R/-D ${DI}·${R} ${B}Enter${R} start/stop ${DI}·${R} ${B}T${R} test"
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
	kw_of "${CL[$(($2 - 1))]:-}"
	[[ $KW != other && ($KV == "$3" || "match $KV" == "$3") ]] && return 0
	printf '\n  %sThe config changed since it was read — press r and try again.%s\n' "$YE" "$R"
	return 1
}

stamp() { STAMP=$(date +%Y%m%d-%H%M%S); }

cfg_save() { # file : CL -> file. Temp file, ssh -G check, backup, then replace.
	local f=$1 tmp err i n=${#CL[@]} b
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
		cp -p -- "$f" "$f.bak-$STAMP" 2>/dev/null && printf '  %sbackup  %s%s\n' "$DI" "${f##*/}.bak-$STAMP" "$R"
		# Keep the newest 10 backups.
		for b in "$f".bak-*; do [[ -e $b ]] && old+=("$b"); done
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

host_rename() {
	local i=$GI f=${H_FILE[$GI]} L=${H_LINE[$GI]} old=${H_ALIAS[$GI]%% *} new a j t key val e out n=0 first ind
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
	CL[L - 1]="${ind}Host ${out}${EOL}"
	# ProxyJump lines that hop through the old alias follow it.
	for ((j = 1; j <= ${#CL[@]}; j++)); do
		trim_to t "${CL[$((j - 1))]%$'\r'}"
		key=${t%%[[:space:]=]*}
		case $key in [Pp][Rr][Oo][Xx][Yy][Jj][Uu][Mm][Pp]) ;; *) continue ;; esac
		val=${t#"$key"}
		val=${val#"${val%%[![:space:]]*}"}
		val=${val#=}
		trim_to val "$val"
		out=""
		local hit=0 IFS_SAVE=$IFS
		IFS=,
		for e in $val; do
			local core=${e#*@}
			core=${core%%:*}
			if [[ $core == "$old" ]]; then
				e=${e/$old/$new}
				hit=1
			fi
			out+="${out:+,}$e"
		done
		IFS=$IFS_SAVE
		if ((hit)); then
			ind=${CL[$((j - 1))]%%[![:space:]]*}
			CL[j - 1]="${ind}${key} ${out}${EOL}"
			n=$((n + 1))
		fi
	done
	((n)) && printf '  %s%s ProxyJump line(s) updated to the new alias.%s\n' "$DI" "$n" "$R"
	printf '\n'
	if cfg_save "$f"; then
		tun_rename_host "$old" "$new"
		term_close "$old renamed to $new" "$GR"
	else
		term_close "rename not written" "$RE"
	fi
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
	[[ -n $GATE ]] || (umask 077 && mkdir -p -- "$TUN_DIR")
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
	tun_pidfile "$1"
	[[ -r $TPF ]] && read -r pid _ <"$TPF"
	ssh_x -S "$TCS" -O exit "$2" 2>/dev/null || { [[ -n $pid ]] && kill "$pid" 2>/dev/null; }
	rm -f -- "$TPF" "$TCS"
	return 0
}

tun_toggle() {
	local i=$GI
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
	[[ ${T_ALIVE[$i]} == alive ]] && tun_down "${T_NAME[$i]}" "${T_HOST[$i]}"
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
	printf '\ncontrol socket %s\n' "$TCS"
	if [[ ${T_ALIVE[$i]} == alive ]]; then
		printf 'state          alive, pid %s, since %s\n' "${T_PID[$i]}" "${T_SINCE[$i]}"
		ssh_x -S "$TCS" -O check "${T_HOST[$i]}" 2>&1 | sed 's/^/  /'
	else
		printf 'state          stopped\n'
	fi
}

# --- Clipboard ----------------------------------------------------------------------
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
	((SHEET == 0)) || {
		not_here R "test all works on the HOSTS sheet"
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

do_agent_a() {
	pre || return
	((SHEET == 2)) || {
		not_here a "a works on the AGENT sheet"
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
	((SHEET == 2)) || {
		not_here A "autostart works on the AGENT sheet"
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
		js_row alias "${H_ALIAS[$i]}" address "${H_HN[$i]}" user "${H_USER[$i]}" port# "${H_PORT[$i]}" jump "${H_JUMP[$i]}"
	done
	js_table keys
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		js_row name "${K_NAME[$i]}" type "${K_TYPE[$i]}" bits# "${K_BITS[$i]}" passphrase "${K_PASS[$i]}" fingerprint "${K_FP[$i]}"
	done
	js_table agent_keys
	for ((i = 0; i < ${#A_FP[@]}; i++)); do
		js_row type "${A_TYPE[$i]}" fingerprint "${A_FP[$i]}" comment "${A_CMT[$i]}"
	done
	js_table tunnels
	for ((i = 0; i < ${#T_NAME[@]}; i++)); do
		js_row name "${T_NAME[$i]}" kind "${T_KIND[$i]}" forward "${T_SPEC[$i]}" host "${T_HOST[$i]}" state "${T_ALIVE[$i]}"
	done
	js_close
}

cli_verb() { # test host : (act_cli, lib/tui.sh)
	local n=$2 i w gi=-1 st msg
	scan_apply <<EOF
$(scan_job)
EOF
	for ((i = 0; i < ${#H_ALIAS[@]}; i++)); do
		((H_WILD[i])) && continue
		for w in ${H_ALIAS[$i]}; do [[ $n == "$w" ]] && gi=$i; done
	done
	if ((gi < 0)); then
		cli_bad "no host named \"$n\" in the ssh config (see --list)"
		return
	fi
	IFS='|' read -r _ _ st msg <<<"$(test_one "$n")"
	if [[ $st == ok ]]; then
		toast "✔ $n: $msg" "$GR"
		cli_done 0
	else
		toast "✖ $n: $msg" "$RE"
		cli_done 1
	fi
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
	--check) # never fall through to the list: its exit 0 would read as "ok"
		printf 'ssh: nothing to check here (no --check)\n' >&2
		exit 3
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
