#!/usr/bin/env bash
# ============================================================================
#  PORTS MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  What is listening, who owns it, live connections, watched ports, baseline.
#  Sheets 01 listening  02 connections  03 check (watched ports)  04 baseline
#  Keys   ↑↓ / j k  move   ←→ / Tab / h l / 1–4  sheet   Enter / o  actions
#         K kill the owner (TERM, then KILL)   t stop it the proper way
#         v view the process  i watch a port  d unwatch  f find a free port
#         R check every watched port   N check in the background, tell a channel
#         B save what listens now as the baseline (Enter there accepts a change)
#         M traffic per port   w count per remote address   x deny an address
#         C capture packets    S rescan as root   p hide loopback   O its tool
#         A auto-refresh off/2/5/10 s   r refresh   / find  ? help  s settings
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Flags  -l / --list [--json]  plain tables, or JSON with nothing probed
#         --check [NAME] [--notify CHANNEL]  watched ports and the baseline,
#         exit 0-3 (docs/guide.md)   -h / --help  this
#  Env    PORTS_BACKEND=ss|netstat|lsof|win  PORTS_REFRESH=0|2|5|10 (default 5)
#         PORTS_WATCH PORTS_BASELINE PORTS_STATE  the three files below
#  Needs  ss, netstat or lsof (Windows: netstat.exe + tasklist.exe), sudo to
#         see other users' sockets, and lib/ports.sh; tcpdump for C
#  Config watch.conf (target|label), baseline.conf, state.conf beside this script
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Ports Manager needs bash."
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
WATCH_FILE=${PORTS_WATCH:-"${SCRIPT_DIR}/watch.conf"}
BASE_FILE=${PORTS_BASELINE:-"${SCRIPT_DIR}/baseline.conf"}
STATE_FILE=${PORTS_STATE:-"${SCRIPT_DIR}/state.conf"}

# Shared TUI runtime, the shared socket parser (lib/ports.sh, also used by
# the firewall and proc tools) and the shared process-ending helpers
# (lib/procs.sh, with the proc tool), all resolved from this script.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"
PT_LIB="${SCRIPT_DIR}/../../lib/ports.sh"
PK_LIB="${SCRIPT_DIR}/../../lib/procs.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
# shellcheck source=../../lib/ports.sh
[[ -r $PT_LIB ]] && . "$PT_LIB"
# shellcheck source=../../lib/procs.sh
[[ -r $PK_LIB ]] && . "$PK_LIB"
# shellcheck source=../../lib/net.sh
[[ -r ${SCRIPT_DIR}/../../lib/net.sh ]] && . "${SCRIPT_DIR}/../../lib/net.sh" # own SSH session, captures
# shellcheck source=../../lib/sched.sh
[[ -r ${SCRIPT_DIR}/../../lib/sched.sh ]] && . "${SCRIPT_DIR}/../../lib/sched.sh" # the background check
# lib/procs.sh: the Windows process table is in use on a Windows host.
PK_WIN_FN=pt_on_win

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 listening  1 connections  2 check  3 baseline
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
TUI_NAME="Ports Manager"
SUBTITLE="listeners, owners, connections"
SHEET_FULL=(LISTENING CONNECTIONS CHECK BASELINE)
SHEET_ABBR=(LSTN CONN CHK BASE)
SHEET_COUNTED=(1 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="actions"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

BK=pending  # pending | win | ss | netstat | lsof | none
BK_NOTE=""  # a problem worth showing
ADMIN=0     # root / sudo scan (Unix), elevated shell (Windows)
SUDO_SCAN=0 # S: scan through sudo -n after a sudo -v in the open terminal
HAVE_DOCKER=0
LOADED=0
JOB="" # scan | probe | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0)
LAST_SCAN=0
HIDE_LO=0
BYR=0          # w: one row per remote address
BW=0 BW_ON=0   # M: traffic wanted / in the scan that is shown
ME=${USER:-${LOGNAME:-}}
case ${PORTS_REFRESH:-5} in 0 | 2 | 5 | 10) AUTO=${PORTS_REFRESH:-5} ;; *) AUTO=5 ;; esac
IDLE_EVERY=0
((AUTO > 0)) && IDLE_EVERY=1

# Listeners (aggregated: one per proto + port + owner pid)
P_PROTO=() P_FAM=() P_PORT=() P_ADDRS=() P_PID=() P_NAME=() P_USER=() P_SVC=()
P_SC=() P_CL=() P_ORD=()
# Per listener, from its clients: state counts, remote-address lists (RR_*)
# and the top remotes (indices into RR_*, best first)
P_EST=() P_CW=() P_OTH=() P_RL=() P_TOPR=() RR_RA=() RR_N=()
# Connections (aggregated: one per owner pid + remote address)
C_PROTO=() C_PID=() C_NAME=() C_USER=() C_RA=() C_RPS=() C_LPS=() C_N=()
C_EST=() C_CW=() C_OTH=() C_ST=() C_ORD=()
# Owners (Unix enrichment): user, elapsed, systemd unit, command line
O_PID=() O_USER=() O_ET=() O_UNIT=() O_CMD=()
# Docker published ports (kept from the last full scan)
K_PROTO=() K_PORT=() K_NAME=() K_CPORT=()
# Watch list and the last probe results (kept across rescans)
W_TGT=() W_LBL=() W_HOST=() W_PORT=() W_LOC=()
R_TGT=() R_RES=() R_MS=() R_AT=() R_SINCE=() R_HIST=() R_EV=() # R_AT, R_SINCE: epoch
RM_RA=() RM_N=() RM_EST=() RM_CW=() RM_OTH=() RM_L=() RM_ORD=() # per remote address
VARS="" # indirect lookup variables made by scan_apply (unset on the next one)

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# --- Small helpers (tool-local) -----------------------------------------------
wcmd() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }
dkr() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' docker "$@"; }

etime_h() { # ps etime ([[dd-]hh:]mm:ss) -> ETH ("3d 4h", "2h 5m", "4m")
	local e=$1 d=0 h=0 m=0 rest
	ETH=$e
	[[ $e =~ ^([0-9]+-)?([0-9]+:)?[0-9]+:[0-9]+$ ]] || return 0
	if [[ $e == *-* ]]; then
		d=${e%%-*}
		e=${e#*-}
	fi
	rest=$e
	case $rest in
	*:*:*)
		h=${rest%%:*}
		rest=${rest#*:}
		;;
	esac
	m=${rest%%:*}
	d=$((10#$d)) h=$((10#$h)) m=$((10#$m))
	if ((d > 0)); then
		ETH="${d}d ${h}h"
	elif ((h > 0)); then
		ETH="${h}h ${m}m"
	else
		ETH="${m}m"
	fi
}

safe_key() { # text -> SK, usable inside a variable name
	SK=${1//[^A-Za-z0-9]/_}
}

# --- Scan (background job) ------------------------------------------------------
docker_map() { # -> K| lines from docker ps (watchdog 8 s)
	local tf="${TMPDIR:-/tmp}/ptd.$$.$RANDOM" pid i=0 line name ports e host cont hp cp proto a b p
	(dkr ps --format '{{.Names}}|{{.Ports}}' >"$tf" 2>/dev/null) &
	pid=$!
	while kill -0 "$pid" 2>/dev/null && ((i < 80)); do
		sleep 0.1
		i=$((i + 1))
	done
	if kill -0 "$pid" 2>/dev/null; then
		kill "$pid" 2>/dev/null
		rm -f -- "$tf"
		return 0
	fi
	wait "$pid" 2>/dev/null
	printf 'D|1\n'
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		name=${line%%|*}
		ports=${line#*|}
		[[ -n $name && $ports == *"->"* ]] || continue
		ports+=","
		while [[ -n $ports ]]; do
			e=${ports%%,*}
			ports=${ports#*,}
			e=${e# }
			[[ $e == *"->"* ]] || continue
			host=${e%%->*}
			cont=${e#*->}
			hp=${host##*:}
			proto=${cont##*/}
			cp=${cont%/*}
			if [[ $hp == *-* ]]; then
				a=${hp%-*} b=${hp#*-}
				[[ $a =~ ^[0-9]+$ && $b =~ ^[0-9]+$ ]] || continue
				((b - a > 200)) && b=$((a + 200))
				for ((p = a; p <= b; p++)); do printf 'K|%s|%s|%s|%s\n' "$proto" "$p" "$name" "$cp"; done
			else
				[[ $hp =~ ^[0-9]+$ ]] && printf 'K|%s|%s|%s|%s\n' "$proto" "$hp" "$name" "$cp"
			fi
		done
	done <"$tf"
	rm -f -- "$tf"
}

scan_job() { # [full|quick] -> B/E, L/N, O, K lines
	prog_total 3
	local mode=${1:-full} out adm=0 note="" pids=" " line f p u e a cl unit t ps_out sud=0
	local -a pre=()
	pt_detect
	if [[ $PT_BK == none ]]; then
		printf 'E|no ss, netstat or lsof found\n'
		return 0
	fi
	if ((SUDO_SCAN)) && [[ $PT_BK != win && ${EUID:-1} != 0 ]] && command -v sudo >/dev/null 2>&1; then
		pre=(sudo -n)
	fi
	if pt_on_win; then
		[[ $mode == full ]] && net session >/dev/null 2>&1 && adm=1
	else
		[[ ${EUID:-1} == 0 ]] && adm=1
	fi
	if ! out=$(pt_collect ${pre[@]+"${pre[@]}"}); then
		if ((${#pre[@]})); then
			note="sudo expired — S asks again"
			pre=()
			out=$(pt_collect) || {
				printf 'E|%s\n' "${PT_ERR:-could not read the socket table}"
				return 0
			}
		else
			printf 'E|%s\n' "${PT_ERR:-could not read the socket table}"
			return 0
		fi
	fi
	((${#pre[@]})) && adm=1 sud=1
	printf 'B|%s|%s|%s|%s|%s\n' "$PT_BK" "$adm" "$mode" "$sud" "$note"
	printf '%s\n' "$out"
	# Owners: one ps for every pid we saw (Unix; Windows names come from tasklist).
	prog_step
	while IFS='|' read -r t a b c d e f g h line; do
		case $t in
		L) p=$e ;;
		N) p=$h ;;
		*) continue ;;
		esac
		[[ -n $p && $pids != *" $p "* ]] && pids+="$p "
	done <<<"$out"
	if ! pt_on_win && [[ $pids != " " ]]; then
		ps_out=$(ps -eo pid=,user=,etime=,args= 2>/dev/null)
		[[ -n $ps_out ]] || ps_out=$(ps -o pid,user,etime,args 2>/dev/null)
		while read -r p u e a; do
			[[ $p =~ ^[0-9]+$ ]] || continue
			[[ $pids == *" $p "* ]] || continue
			unit=""
			if [[ -r /proc/$p/cgroup ]]; then
				while IFS= read -r cl || [[ -n $cl ]]; do
					case $cl in *.service*)
						t=${cl%.service*}
						t=${t##*/}
						[[ $t == user@* ]] || unit="$t.service"
						;;
					esac
				done <"/proc/$p/cgroup"
			fi
			printf 'O|%s|%s|%s|%s|%s\n' "$p" "$u" "$e" "$unit" "${a//|/!}"
		done <<<"$ps_out"
	fi
	prog_step
	if [[ $mode == full ]] && command -v docker >/dev/null 2>&1; then
		docker_map
	fi
	if ((BW)) && [[ $PT_BK == ss || $PT_BK == lsof ]]; then bw_job ${pre[@]+"${pre[@]}"}; fi
	prog_step
	return 0
}

scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k got=0 x v kk r
	local dock=0 n nk=0
	for v in $VARS; do unset "$v"; done
	VARS=""
	P_PROTO=() P_FAM=() P_PORT=() P_ADDRS=() P_PID=() P_NAME=() P_USER=() P_SVC=()
	P_SC=() P_CL=() P_ORD=()
	P_EST=() P_CW=() P_OTH=() P_RL=() P_TOPR=() RR_RA=() RR_N=()
	C_PROTO=() C_PID=() C_NAME=() C_USER=() C_RA=() C_RPS=() C_LPS=() C_N=()
	C_EST=() C_CW=() C_OTH=() C_ST=() C_ORD=()
	O_PID=() O_USER=() O_ET=() O_UNIT=() O_CMD=()
	local -a nk_proto=() nk_port=() nk_name=() nk_cport=()
	local -a nl=() # connection lines, applied after the listeners
	BK_NOTE="" BW_ON=0
	while IFS='|' read -r tag a b c d e f g h i j k; do
		case $tag in
		E)
			BK=none BK_NOTE=$a got=1
			;;
		B)
			BK=$a BK_NOTE=$e got=1
			# Windows elevation is only probed on full scans (net session is slow).
			if [[ $c == full || $a != win ]]; then ADMIN=${b:-0}; fi
			[[ $d == 1 ]] || SUDO_SCAN=0
			;;
		L)
			# a=proto b=fam c=addr d=port e=pid f=name g=user h=services
			safe_key "${a}_${d}_${e:-x}"
			v="_PL_$SK"
			if [[ -n ${!v:-} ]]; then
				x=${!v}
				[[ " ${P_ADDRS[$x]} " == *" $c "* ]] || P_ADDRS[x]+=" $c"
				[[ ${P_FAM[$x]} == "$b" ]] || P_FAM[x]=46
			else
				x=${#P_PORT[@]}
				printf -v "$v" '%s' "$x"
				VARS+=" $v"
				P_PROTO+=("$a")
				P_FAM+=("$b")
				P_PORT+=("$d")
				P_ADDRS+=("$c")
				P_PID+=("$e")
				P_NAME+=("$f")
				P_USER+=("$g")
				P_SVC+=("$h")
				P_SC+=("")
				P_CL+=(0)
				P_EST+=(0)
				P_CW+=(0)
				P_OTH+=(0)
				P_RL+=("")
				P_TOPR+=("")
			fi
			pt_scope "$c"
			case ${P_SC[$x]}/$PT_SC in
			any/* | public/lan | public/loopback | lan/loopback) ;;
			*) P_SC[x]=$PT_SC ;;
			esac
			v="_PP_${a}_$d" # port in use (any owner), for the free-port finder
			[[ -n ${!v:-} ]] || {
				printf -v "$v" 1
				VARS+=" $v"
			}
			;;
		N) nl+=("$a|$b|$c|$d|$e|$f|$g|$h|$i|$j") ;;
		O)
			v="_PO_$a"
			printf -v "$v" '%s' "${#O_PID[@]}"
			VARS+=" $v"
			O_PID+=("$a")
			O_USER+=("$b")
			etime_h "$c"
			O_ET+=("$ETH")
			O_UNIT+=("$d")
			O_CMD+=("$e")
			;;
		D) dock=1 ;;
		T) bw_apply "$a" "$b" "$c" "$d" "$e" ;;
		K)
			nk_proto+=("$a")
			nk_port+=("$b")
			nk_name+=("$c")
			nk_cport+=("$d")
			;;
		esac
	done
	((got)) || return 1
	if ((dock)); then
		K_PROTO=(${nk_proto[@]+"${nk_proto[@]}"})
		K_PORT=(${nk_port[@]+"${nk_port[@]}"})
		K_NAME=(${nk_name[@]+"${nk_name[@]}"})
		K_CPORT=(${nk_cport[@]+"${nk_cport[@]}"})
		HAVE_DOCKER=1
	fi
	for ((x = 0; x < ${#K_PORT[@]}; x++)); do
		v="_PK_${K_PROTO[$x]}_${K_PORT[$x]}"
		[[ -n ${!v:-} ]] && continue
		printf -v "$v" '%s' "$x"
		VARS+=" $v"
	done
	# Connections: aggregate per owner + remote address; count clients per listener.
	local line pr fam la lp ra rp st pid nm us li
	for line in ${nl[@]+"${nl[@]}"}; do
		IFS='|' read -r pr fam la lp ra rp st pid nm us <<<"$line"
		safe_key "${pr}_${lp}_${pid:-x}"
		v="_PL_$SK"
		if [[ -n ${!v:-} ]]; then
			li=${!v}
			P_CL[li]=$((P_CL[li] + 1))
			case $st in
			ESTABLISHED) P_EST[li]=$((P_EST[li] + 1)) ;;
			CLOSE_WAIT) P_CW[li]=$((P_CW[li] + 1)) ;;
			*) P_OTH[li]=$((P_OTH[li] + 1)) ;;
			esac
			safe_key "${li}_${ra}"
			v="_PRR_$SK"
			if [[ -n ${!v:-} ]]; then
				RR_N[${!v}]=$((RR_N[${!v}] + 1))
			else
				printf -v "$v" '%s' "${#RR_RA[@]}"
				VARS+=" $v"
				P_RL[li]+=" ${#RR_RA[@]}"
				RR_RA+=("$ra")
				RR_N+=(1)
			fi
		fi
		safe_key "${pid:-x}_${ra}"
		v="_PC_$SK"
		if [[ -n ${!v:-} ]]; then
			x=${!v}
			C_N[x]=$((C_N[x] + 1))
			[[ " ${C_RPS[$x]} " == *" $rp "* ]] || C_RPS[x]+=" $rp"
			[[ " ${C_LPS[$x]} " == *" $lp "* ]] || C_LPS[x]+=" $lp"
		else
			x=${#C_RA[@]}
			printf -v "$v" '%s' "$x"
			VARS+=" $v"
			C_PROTO+=("$pr")
			C_PID+=("$pid")
			C_NAME+=("$nm")
			C_USER+=("$us")
			C_RA+=("$ra")
			C_RPS+=("$rp")
			C_LPS+=("$lp")
			C_N+=(1)
			C_EST+=(0)
			C_CW+=(0)
			C_OTH+=(0)
			C_ST+=("")
		fi
		case $st in
		ESTABLISHED) C_EST[x]=$((C_EST[x] + 1)) ;;
		CLOSE_WAIT) C_CW[x]=$((C_CW[x] + 1)) ;;
		*)
			C_OTH[x]=$((C_OTH[x] + 1))
			C_ST[x]=$st
			;;
		esac
	done
	# Order: listeners by port (then proto), connections by process then count.
	local y j2 ins
	for ((x = 0; x < ${#P_PORT[@]}; x++)); do
		ins=${#P_ORD[@]}
		for ((y = 0; y < ${#P_ORD[@]}; y++)); do
			j2=${P_ORD[$y]}
			if ((P_PORT[x] < P_PORT[j2])) || { ((P_PORT[x] == P_PORT[j2])) && [[ ${P_PROTO[$x]} < ${P_PROTO[$j2]} ]]; }; then
				ins=$y
				break
			fi
		done
		P_ORD=(${P_ORD[@]+"${P_ORD[@]:0:ins}"} "$x" ${P_ORD[@]+"${P_ORD[@]:ins}"})
	done
	for ((x = 0; x < ${#C_RA[@]}; x++)); do
		ins=${#C_ORD[@]}
		for ((y = 0; y < ${#C_ORD[@]}; y++)); do
			j2=${C_ORD[$y]}
			if [[ ${C_NAME[$x]} < ${C_NAME[$j2]} ]] || { [[ ${C_NAME[$x]} == "${C_NAME[$j2]}" ]] && ((C_N[x] > C_N[j2])); }; then
				ins=$y
				break
			fi
		done
		C_ORD=(${C_ORD[@]+"${C_ORD[@]:0:ins}"} "$x" ${C_ORD[@]+"${C_ORD[@]:ins}"})
	done
	# The panes' rankings, once per scan (a busy server has thousands of
	# clients): the 6 busiest remotes per listener, and per owner pid its
	# 6 busiest connection rows (C_ORD is by name, then count, so each
	# pid's own rows already come busiest first).
	local b bv n
	for ((li = 0; li < ${#P_PORT[@]}; li++)); do
		[[ -n ${P_RL[$li]} ]] || continue
		for ((n = 0; n < 6; n++)); do
			b=-1 bv=0
			for y in ${P_RL[$li]}; do
				((RR_N[y] > bv)) || continue
				[[ " ${P_TOPR[$li]} " == *" $y "* ]] && continue
				b=$y bv=${RR_N[$y]}
			done
			((b < 0)) && break
			P_TOPR[li]+="${P_TOPR[$li]:+ }$b"
		done
	done
	for x in ${C_ORD[@]+"${C_ORD[@]}"}; do
		safe_key "${C_PID[$x]:-x}"
		v="_PQT_$SK"
		n=0
		for y in ${!v:-}; do n=$((n + 1)); done
		((n < 6)) || continue
		[[ -n ${!v:-} ]] || VARS+=" $v"
		printf -v "$v" '%s' "${!v:-}${!v:+ }$x"
	done
	remotes
	base_eval
	return 0
}

# --- Watch list -------------------------------------------------------------------
parse_target() { # text -> TH (host, "" = this machine) TP (port); 1 when invalid
	local t=$1
	TH="" TP=""
	if [[ $t =~ ^[0-9]+$ ]]; then
		TP=$t
	elif [[ $t == \[*\]:* ]]; then
		TH=${t%]:*}
		TH=${TH#[}
		TP=${t##*:}
	elif [[ $t == *:* && $t != *:*:* ]]; then
		TH=${t%:*}
		TP=${t##*:}
	else
		return 1
	fi
	[[ $TP =~ ^[0-9]+$ ]] && ((10#$TP >= 1 && 10#$TP <= 65535)) || return 1
	TP=$((10#$TP))
	[[ -z $TH || $TH =~ ^[A-Za-z0-9._:-]+$ ]] || return 1
	case $TH in localhost | 127.0.0.1 | ::1) TH="" ;; esac
	return 0
}

load_watch() {
	local line t l
	W_TGT=() W_LBL=() W_HOST=() W_PORT=() W_LOC=()
	[[ -r $WATCH_FILE ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		case $line in "" | \#*) continue ;; esac
		t=${line%%|*}
		l=""
		[[ $line == *"|"* ]] && l=${line#*|}
		t=${t// /}
		parse_target "$t" || continue
		W_TGT+=("$t")
		W_LBL+=("$l")
		W_HOST+=("$TH")
		W_PORT+=("$TP")
		if [[ -z $TH ]]; then W_LOC+=(1); else W_LOC+=(0); fi
	done <"$WATCH_FILE"
}

res_of() { # target -> RI (index into R_*) or 1
	local i
	for ((i = 0; i < ${#R_TGT[@]}; i++)); do
		[[ ${R_TGT[$i]} == "$1" ]] && RI=$i && return 0
	done
	return 1
}

listener_of() { # port -> LI, the first listener on that port (tcp first); 1 when none
	local i
	for i in ${P_ORD[@]+"${P_ORD[@]}"}; do
		[[ ${P_PORT[$i]} == "$1" && ${P_PROTO[$i]} == tcp ]] && LI=$i && return 0
	done
	for i in ${P_ORD[@]+"${P_ORD[@]}"}; do
		[[ ${P_PORT[$i]} == "$1" ]] && LI=$i && return 0
	done
	return 1
}

probe_job() { # target… -> Q|target|result|ms (in parallel, 3 s each)
	local d="${TMPDIR:-/tmp}/ptq.$$.$RANDOM" t i=0 f line
	local -a kids=()
	mkdir -p "$d" || return 1
	for t in "$@"; do
		parse_target "$t" || continue
		(
			pt_tcp_probe "${TH:-127.0.0.1}" "$TP" 3
			printf 'Q|%s|%s|%s\n' "$t" "$PT_PR" "$PT_MS" >"$d/$i"
		) &
		kids+=("$!")
		i=$((i + 1))
	done
	# Only our probes: a bare `wait` would also wait for jobs the caller started.
	((${#kids[@]})) && wait "${kids[@]}" 2>/dev/null
	for f in "$d"/*; do
		[[ -f $f ]] || continue
		while IFS= read -r line; do printf '%s\n' "$line"; done <"$f"
	done
	rm -rf -- "$d"
}

probe_apply() { # stdin: probe_job output
	local tag t r ms
	while IFS='|' read -r tag t r ms; do
		[[ $tag == Q ]] || continue
		if ! res_of "$t"; then
			RI=${#R_TGT[@]}
			R_TGT+=("$t") R_RES+=("") R_MS+=("") R_AT+=(0) R_SINCE+=(0) R_HIST+=("") R_EV+=("")
		fi
		at_now
		R_RES[RI]=$r R_MS[RI]=$ms R_AT[RI]=$NOW
		hist_add "$RI"
	done
}

# --- Results over time, and telling a channel ----------------------------------------
# state.conf (written by the tool):
#   H|target|result|ms|at|since|samples|events
#                    the last probe, when the target last went up or down, the last
#                    60 samples ("u" or "d", newest last) and the last 24 changes
#                    ("epoch:u" or "epoch:d")
#   N|channel|key|up or down     what a channel was told last
#   S|minutes|channel            the background check, as it was set up
# A scheduled --check writes it while the TUI is open: whoever changes R_* or TL_*
# calls state_open first (lock, read again), and save_state ends it.
EPOCH0="" EVERY=0 NCHAN=""
TL_CH=() TL_KEY=() TL_ST=()

at_now() { # -> NOW, seconds since 1970 (one fork per process before bash 4.2)
	[[ -n $EPOCH0 ]] || { ut_now && EPOCH0=$((UT_AT - SECONDS)); }
	NOW=$((EPOCH0 + SECONDS))
}

span_of() { # seconds -> AGO ("40s", "5m", "3h", "2d")
	local d=$1
	((d < 0)) && d=0
	if ((d < 60)); then AGO="${d}s"; elif ((d < 3600)); then AGO="$((d / 60))m"; elif ((d < 172800)); then AGO="$((d / 3600))h"; else AGO="$((d / 86400))d"; fi
}

ago_of() { # epoch -> AGO
	at_now
	span_of "$((NOW - $1))"
}

load_state() {
	local t a b c d e f g
	[[ -r $STATE_FILE ]] || return 0
	R_TGT=() R_RES=() R_MS=() R_AT=() R_SINCE=() R_HIST=() R_EV=()
	TL_CH=() TL_KEY=() TL_ST=()
	while IFS='|' read -r t a b c d e f g; do
		case $t in
		H)
			[[ $b == open || $b == closed || $b == timeout ]] || continue
			[[ $c =~ ^[0-9]{1,9}$ ]] || c=""
			[[ $d =~ ^[0-9]{1,12}$ && $e =~ ^[0-9]{1,12}$ && $f != *[!ud]* && $g != *[!0-9ud:\ ]* ]] || continue
			R_TGT+=("$a") R_RES+=("$b") R_MS+=("$c") R_AT+=("$d") R_SINCE+=("$e") R_HIST+=("$f") R_EV+=("$g")
			;;
		N) [[ $c == up || $c == down ]] && TL_CH+=("$a") TL_KEY+=("$b") TL_ST+=("$c") ;;
		S) [[ $a =~ ^[0-9]{1,2}$ ]] && EVERY=$a NCHAN=$b ;;
		esac
	done <"$STATE_FILE"
}

state_open() {
	# Without the lock the worst case is one lost sample: never a reason to stop.
	declare -F ut_lock >/dev/null && ut_lock "$STATE_FILE.lock" 2 2>/dev/null
	load_state
}

save_state() { # 1 = not written
	local i keep=" " t="$STATE_FILE.tmp.$$"
	for i in ${W_TGT[@]+"${W_TGT[@]}"}; do keep+="$i "; done
	(
		umask 077
		exec >"$t" || exit 1
		printf '# Ports state (written by the tool)\n'
		((EVERY)) && printf 'S|%s|%s\n' "$EVERY" "$NCHAN"
		for ((i = 0; i < ${#R_TGT[@]}; i++)); do
			[[ $keep == *" ${R_TGT[$i]} "* ]] || continue
			printf 'H|%s|%s|%s|%s|%s|%s|%s\n' "${R_TGT[$i]}" "${R_RES[$i]}" "${R_MS[$i]}" "${R_AT[$i]}" \
				"${R_SINCE[$i]}" "${R_HIST[$i]}" "${R_EV[$i]}"
		done
		for ((i = 0; i < ${#TL_KEY[@]}; i++)); do
			# "up" is what a channel assumes anyway.
			[[ ${TL_ST[$i]} == down ]] && printf 'N|%s|%s|down\n' "${TL_CH[$i]}" "${TL_KEY[$i]}"
		done
		:
	) 2>/dev/null && mv -f -- "$t" "$STATE_FILE" 2>/dev/null
	i=$?
	if ((i)); then rm -f -- "$t" 2>/dev/null; else declare -F own_like >/dev/null && own_like "$STATE_FILE"; fi
	declare -F ut_unlock >/dev/null && ut_unlock "$STATE_FILE.lock"
	return "$i"
}

hist_add() { # index of R_* : count its R_RES as one more sample
	local i=$1 s=d was e
	[[ ${R_RES[$i]} == open ]] && s=u
	was=${R_HIST[$i]: -1}
	R_HIST[i]+=$s
	((${#R_HIST[$i]} > 60)) && R_HIST[i]=${R_HIST[$i]: -60}
	[[ $s == "$was" ]] && return 0
	R_SINCE[i]=${R_AT[$i]}
	[[ -n $was ]] || return 0
	e="${R_EV[$i]}${R_EV[$i]:+ }${R_AT[$i]}:$s"
	# shellcheck disable=SC2086 # words on purpose: digits, u, d and colons only
	set -- $e
	while (($# > 24)); do shift; done
	R_EV[i]="$*"
}

ports_channels() { # read notify.conf -> NT_NAME ; 1 + NT_ERR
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

# What --check found goes into TK_* : key, up or down, the line to say. A channel
# hears of a key once when it goes down and once when it is back, over all runs;
# never told = up, so trouble found on the first run is news.
TK_KEY=() TK_ST=() TK_TXT=()
tell() { # channel
	local ch=$1 i n st lv w names body
	local -a hit
	for st in down up; do
		hit=() names="" body="" n=0
		for ((i = 0; i < ${#TK_KEY[@]}; i++)); do
			[[ ${TK_ST[$i]} == "$st" ]] || continue
			w=up
			told_of "$ch" "${TK_KEY[$i]}" && w=${TL_ST[$TI]}
			[[ $w == "$st" ]] && continue
			hit+=("${TK_KEY[$i]}")
			names+="${names:+, }${TK_KEY[$i]}"
			body+="${TK_TXT[$i]}"$'\n'
		done
		((${#hit[@]})) || continue
		lv=crit w="ports"
		[[ $st == up ]] && lv=ok w="ports, back to normal"
		tell_send "$ch" "${HOSTNAME:-host}: $w: $names" "$body" "$lv" || continue # due again next time
		for n in "${hit[@]}"; do told_set "$ch" "$n" "$st"; done
	done
}

tell_send() { # channel title text level : 0 told, or the channel never wants it
	local i
	ports_channels || {
		printf 'ports: not sent to %s: %s\n' "$1" "$NT_ERR" >&2
		return 1
	}
	if nt_find "$1"; then
		nt_opt "${NT_OPT[$NT_I]}" min ok
		nt_rank "$NT_OV"
		i=$NT_RK
		nt_rank "$4"
		((NT_RK < i)) && return 0
	fi
	nt_send "$1" "$2" "$3" "$4"
	case $? in
	0) return 0 ;;
	3) return 1 ;; # held back by quiet= (or a dry run)
	esac
	printf 'ports: not sent to %s: %s\n' "$1" "$NT_ERR" >&2
	return 1
}

SC_TAG=cli-toolbox-ports-check
SCHED_MIN="1 2 5 10 15 20 30 60"
sched_ok() { # 1 + MSG when nothing can be scheduled here
	MSG=""
	if ! declare -F sc_cmd >/dev/null; then
		MSG="needs lib/sched.sh from the toolbox"
	elif [[ -n ${PORTS_WATCH:-}${PORTS_STATE:-}${PORTS_BASELINE:-}${PORTS_BACKEND:-} ]]; then
		MSG="a PORTS_ variable is set: a scheduled run would not see it"
	else
		sc_backend
		[[ $SC_BE == none ]] && MSG="no scheduler here (crontab or schtasks)"
	fi
	[[ -z $MSG ]]
}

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
	state_open
	EVERY=$m NCHAN=$ch
	save_state || say "could not write $STATE_FILE"
	return 0
}

do_sched() { # N : check without the tool, and tell a channel
	local ev=off ch=none names="" i
	action_busy && return
	if ! sched_ok; then
		toast "$MSG" "$YE"
		return
	fi
	ports_channels || names="" # the reason is said below
	for i in ${NT_NAME[@]+"${NT_NAME[@]}"}; do names+="|$i"; done
	term_open "Check in the background"
	sc_state "$SC_TAG"
	[[ $SC_ST == on && $EVERY != 0 ]] && ev="$EVERY min"
	[[ -n $NCHAN && "$names|" == *"|$NCHAN|"* ]] && ch=$NCHAN
	form_new
	form_add ev run pick "$ev" "" "off|1 min|2 min|5 min|10 min|15 min|20 min|30 min|60 min"
	form_add ch tell pick "$ch" "once when something changes, once when it is back" "none$names"
	sc_where "$SC_TAG"
	i="no baseline is saved yet (B)"
	((BASE_ON)) && i="the listeners are compared with the baseline"
	form_note "Runs \"ports --check\" from $SC_WHERE, also while this tool is closed: each run connects to the ${#W_TGT[@]} watched port(s); $i."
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
	if ((ev == 0)) && [[ $SC_ST != on ]]; then
		term_close "nothing is scheduled"
	elif ! sched_put "$ev" "$ch"; then
		term_close "the schedule was not changed" "$RE"
	elif ((ev)); then
		term_close "checked every $ev min${ch:+, telling $ch}" "$GR"
	else
		term_close "the background check is removed" "$GR"
	fi
}

# --- Baseline (what should be listening) ----------------------------------------------
# baseline.conf: "@|epoch|root", then one line per listener
# "proto|port|scope|programs|addresses" (programs: comma-separated, "" = the owner
# was not visible). A port is known by proto and number. Two exceptions, or every
# restart would be news: a UDP socket on a dynamic port is some program's client
# side and is left out, and a TCP listener on one is known by its program.
BASE_HEAD="# Ports baseline: what should be listening (written by the ports tool, B saves it)"
BASE_ON=0 BASE_AT=0 BASE_ROOT=0 BASE_LOST="" DYN=49152
BL_PROTO=() BL_PORT=() BL_SC=() BL_NM=() BL_ADDR=()
GC_PROTO=() GC_PORT=() GC_SC=() GC_NM=() GC_ADDR=() GC_IX=()
DF_K=() DF_BL=() DF_GC=() P_DF=()

base_load() {
	local a b c d e
	BASE_ON=0 BASE_AT=0 BASE_ROOT=0
	BL_PROTO=() BL_PORT=() BL_SC=() BL_NM=() BL_ADDR=()
	DYN=49152
	if [[ -r /proc/sys/net/ipv4/ip_local_port_range ]]; then
		read -r a b </proc/sys/net/ipv4/ip_local_port_range
		[[ $a =~ ^[0-9]+$ ]] && ((a >= 1024)) && DYN=$a
	fi
	[[ -r $BASE_FILE ]] || return 0
	while IFS='|' read -r a b c d e; do
		e=${e%$'\r'}
		case $a in
		@)
			[[ $b =~ ^[0-9]{1,12}$ ]] && BASE_AT=$b BASE_ON=1
			[[ ${c%$'\r'} == 1 ]] && BASE_ROOT=1
			;;
		tcp | udp)
			[[ $b =~ ^[0-9]{1,5}$ ]] || continue
			case $c in loopback | lan | public | any) ;; *) continue ;; esac
			BL_PROTO+=("$a") BL_PORT+=("$((10#$b))") BL_SC+=("$c") BL_NM+=("$d") BL_ADDR+=("$e")
			;;
		esac
	done <"$BASE_FILE"
}

scope_rank() { # loopback | lan | public | any -> SR
	case $1 in loopback) SR=0 ;; lan) SR=1 ;; public) SR=2 ;; *) SR=3 ;; esac
}

base_now() { # the listeners of this scan as baseline rows -> GC_* ; P_ORD is by port and proto, so one port's rows are neighbours
	local i n a k=-1 was=""
	GC_PROTO=() GC_PORT=() GC_SC=() GC_NM=() GC_ADDR=() GC_IX=()
	for i in ${P_ORD[@]+"${P_ORD[@]}"}; do
		[[ ${P_PROTO[$i]} == udp ]] && ((P_PORT[i] >= DYN)) && continue
		n=${P_NAME[$i]//,/;}
		if [[ "${P_PROTO[$i]}/${P_PORT[$i]}" != "$was" ]]; then
			was="${P_PROTO[$i]}/${P_PORT[$i]}"
			k=$((k + 1))
			GC_PROTO+=("${P_PROTO[$i]}") GC_PORT+=("${P_PORT[$i]}") GC_SC+=("${P_SC[$i]}")
			GC_NM+=("$n") GC_ADDR+=("${P_ADDRS[$i]# }") GC_IX+=("$i")
			continue
		fi
		[[ -n $n && ",${GC_NM[$k]}," != *",$n,"* ]] && GC_NM[k]+="${GC_NM[$k]:+,}$n"
		for a in ${P_ADDRS[$i]}; do
			[[ " ${GC_ADDR[$k]} " == *" $a "* ]] || GC_ADDR[k]+=" $a"
		done
		scope_rank "${GC_SC[$k]}"
		a=$SR
		scope_rank "${P_SC[$i]}"
		((SR > a)) && GC_SC[k]=${P_SC[$i]}
	done
}

base_eval() { # -> DF_K (new wider owner gone same) DF_BL / DF_GC (index or -1), worst first ; P_DF, the same per listener
	local i k t ix=" " used=" " kind n a
	DF_K=() DF_BL=() DF_GC=() P_DF=() BASE_LOST=""
	((BASE_ON)) && [[ $BK != none && $BK != pending ]] || return 0
	# lsof without root does not list other users' sockets at all.
	if [[ $BK == lsof && $ADMIN != "$BASE_ROOT" ]]; then
		t=without
		((BASE_ROOT)) && t=as
		BASE_LOST="the baseline was saved $t root and this scan was not: the ports of other users would read as changes"
	fi
	[[ -z $BASE_LOST ]] || return 0
	base_now
	for ((i = 0; i < ${#BL_PORT[@]}; i++)); do ix+="${BL_PROTO[$i]}/${BL_PORT[$i]}=$i "; done
	local -a gk=() gb=()
	for ((k = 0; k < ${#GC_PORT[@]}; k++)); do
		i=-1
		if [[ ${GC_PROTO[$k]} == tcp && -n ${GC_NM[$k]} ]] && ((GC_PORT[k] >= DYN)); then
			for ((a = 0; a < ${#BL_PORT[@]}; a++)); do
				((BL_PORT[a] >= DYN)) && [[ ${BL_PROTO[$a]} == tcp && ${BL_NM[$a]} == "${GC_NM[$k]}" ]] || continue
				used+="$a "
				# The widest of its rows counts: which port is which is not known.
				scope_rank "${BL_SC[$a]}"
				t=$SR
				((i < 0)) || scope_rank "${BL_SC[$i]}"
				((i < 0 || t > SR)) && i=$a
			done
		fi
		t="${GC_PROTO[$k]}/${GC_PORT[$k]}="
		if ((i < 0)) && [[ $ix == *" $t"* ]]; then
			t=${ix#*" $t"}
			i=${t%% *}
			used+="$i "
		fi
		gb+=("$i")
		if ((i < 0)); then
			gk+=(new)
			continue
		fi
		kind=same
		if [[ -n ${BL_NM[$i]} && -n ${GC_NM[$k]} ]]; then
			t=${GC_NM[$k]},
			while [[ -n $t ]]; do
				n=${t%%,*} t=${t#*,}
				[[ ",${BL_NM[$i]}," == *",$n,"* ]] || kind=owner
			done
		fi
		scope_rank "${BL_SC[$i]}"
		a=$SR
		scope_rank "${GC_SC[$k]}"
		((SR > a)) && kind=wider
		gk+=("$kind")
	done
	for kind in new wider owner gone same; do
		if [[ $kind == gone ]]; then
			for ((i = 0; i < ${#BL_PORT[@]}; i++)); do
				[[ $used == *" $i "* ]] || DF_K+=(gone) DF_BL+=("$i") DF_GC+=(-1)
			done
			continue
		fi
		for ((k = 0; k < ${#gk[@]}; k++)); do
			[[ ${gk[$k]} == "$kind" ]] || continue
			DF_K+=("$kind") DF_BL+=("${gb[$k]}") DF_GC+=("$k")
			[[ $kind == same ]] && continue
			for ((i = GC_IX[k]; i < ${#P_PORT[@]}; i++)); do
				[[ ${P_PROTO[$i]}/${P_PORT[$i]} == "${GC_PROTO[$k]}/${GC_PORT[$k]}" ]] && P_DF[i]=$kind
			done
			for ((i = 0; i < GC_IX[k]; i++)); do
				[[ ${P_PROTO[$i]}/${P_PORT[$i]} == "${GC_PROTO[$k]}/${GC_PORT[$k]}" ]] && P_DF[i]=$kind
			done
		done
	done
	return 0
}

df_row() { # row -> DF_PR DF_PO DF_NM (program) DF_TXT (what changed, in words) DF_LV (ok warn crit)
	local b=${DF_BL[$1]} g=${DF_GC[$1]}
	DF_LV=warn
	if ((g >= 0)); then
		DF_PR=${GC_PROTO[$g]} DF_PO=${GC_PORT[$g]} DF_NM=${GC_NM[$g]}
	else
		DF_PR=${BL_PROTO[$b]} DF_PO=${BL_PORT[$b]} DF_NM=${BL_NM[$b]}
	fi
	case ${DF_K[$1]} in
	new) DF_TXT="new: ${DF_NM:-an unknown program} listens on ${GC_ADDR[$g]}" ;;
	wider) DF_TXT="reachable from further away: was ${BL_ADDR[$b]}, now ${GC_ADDR[$g]}${DF_NM:+ ($DF_NM)}" ;;
	owner) DF_TXT="another program: was ${BL_NM[$b]}, now $DF_NM" ;;
	gone) DF_TXT="gone: ${DF_NM:-a program} no longer listens" ;;
	*) DF_TXT="as in the baseline" DF_LV=ok ;;
	esac
	case ${DF_K[$1]} in new | wider)
		pt_risk "$DF_PO"
		((PT_RK)) && [[ ${GC_SC[$g]} != loopback ]] && DF_LV=crit
		;;
	esac
	return 0
}

base_write() { # BL_* and BASE_AT, BASE_ROOT -> baseline.conf
	local i t="$BASE_FILE.tmp.$$"
	gate "write $BASE_FILE" || return 1
	{
		printf '%s\n@|%s|%s\n' "$BASE_HEAD" "$BASE_AT" "$BASE_ROOT"
		for ((i = 0; i < ${#BL_PORT[@]}; i++)); do
			printf '%s|%s|%s|%s|%s\n' "${BL_PROTO[$i]}" "${BL_PORT[$i]}" "${BL_SC[$i]}" "${BL_NM[$i]}" "${BL_ADDR[$i]}"
		done
	} 2>/dev/null >"$t" && mv -f -- "$t" "$BASE_FILE" 2>/dev/null && own_like "$BASE_FILE" && return 0
	rm -f -- "$t" 2>/dev/null
	return 1
}

base_save() { # the listeners of this scan become the baseline ; 1 = not written
	base_now
	ut_now
	BL_PROTO=(${GC_PROTO[@]+"${GC_PROTO[@]}"}) BL_PORT=(${GC_PORT[@]+"${GC_PORT[@]}"}) BL_SC=(${GC_SC[@]+"${GC_SC[@]}"})
	BL_NM=(${GC_NM[@]+"${GC_NM[@]}"}) BL_ADDR=(${GC_ADDR[@]+"${GC_ADDR[@]}"})
	BASE_AT=$UT_AT BASE_ROOT=$ADMIN
	base_write
	local rc=$?
	base_load
	base_eval
	return "$rc"
}

base_drop() { # index : one row less
	local v
	for v in BL_PROTO BL_PORT BL_SC BL_NM BL_ADDR; do
		eval "$v=(\${$v[@]+\"\${$v[@]:0:$1}\"} \${$v[@]+\"\${$v[@]:$(($1 + 1))}\"})"
	done
}

do_baseline() { # B
	need_bk || return
	action_busy && return
	local n
	base_now
	n=${#GC_PORT[@]}
	term_open "Save the baseline"
	say "The $n ports that are listening now become what is expected. The BASELINE sheet and --check then report a new listener, one that is gone, one reachable from further away, and another program on a known port."
	say "Client sockets are left out (UDP from port $DYN up)."
	if ((! ADMIN)) && ! pt_on_win; then
		say "Without root the programs of other users are not known: only their ports are compared. S rescans as root."
	fi
	if ((BASE_ON)); then
		ago_of "$BASE_AT"
		say "It replaces the one saved $AGO ago."
	fi
	printf '\n'
	if ! confirm_yes "  Save $n ports as the baseline? [y/N] "; then
		term_close "baseline unchanged"
	elif base_save; then
		cli_done 0
		term_close "✔ baseline saved: $n ports" "$GR"
	else
		cli_done 1
		term_close "could not write $BASE_FILE" "$RE"
	fi
}

do_accept() { # Enter on BASELINE : this one change is fine
	local k pr po b g a
	if ((! BASE_ON)); then
		do_baseline
		return
	fi
	sel_gi || return
	action_busy && return
	df_row "$GI"
	k=${DF_K[$GI]} pr=$DF_PR po=$DF_PO
	if [[ $k == same ]]; then
		toast "$pr/$po is as expected" "$DI"
		return
	fi
	term_open "Baseline — $pr/$po"
	say "$DF_TXT"
	printf '\n'
	if ! confirm_yes "  Accept this as expected from now on? [y/N] "; then
		term_close "baseline unchanged"
		return
	fi
	base_load # another copy of this tool may have written it
	base_eval
	for ((a = 0; a < ${#DF_K[@]}; a++)); do
		df_row "$a"
		[[ ${DF_K[$a]} == "$k" && $DF_PR == "$pr" && $DF_PO == "$po" ]] && break
	done
	if ((a == ${#DF_K[@]})); then
		term_close "the baseline was changed meanwhile: look again" "$YE"
		return
	fi
	b=${DF_BL[$a]} g=${DF_GC[$a]}
	if ((g < 0)); then
		base_drop "$b"
	else
		((b >= 0)) || b=${#BL_PORT[@]}
		BL_PROTO[b]=${GC_PROTO[$g]} BL_PORT[b]=${GC_PORT[$g]} BL_SC[b]=${GC_SC[$g]}
		BL_NM[b]=${GC_NM[$g]} BL_ADDR[b]=${GC_ADDR[$g]}
	fi
	base_write
	a=$?
	base_load
	base_eval
	if ((a)); then
		term_close "could not write $BASE_FILE" "$RE"
	else
		term_close "✔ $pr/$po accepted" "$GR"
	fi
}

# --- Traffic (M) ------------------------------------------------------------------------
# Linux: the byte counters of every TCP socket (ss -i), read twice a second apart.
# macOS: nettop counts per process. Nothing else here has counters, and UDP has none.
bw_ok() { # 1 + MSG when this system has no counters
	MSG=""
	case $BK in
	ss) ;;
	lsof) command -v nettop >/dev/null 2>&1 || MSG="traffic needs ss (Linux) or nettop (macOS)" ;;
	win) MSG="Windows counts no bytes per connection without extra rights: not available here" ;;
	*) MSG="traffic needs ss (iproute2); $BK has no byte counters" ;;
	esac
	[[ -z $MSG ]]
}

# stdin: two samples of "ss -Htinp" with a line "#" between them. Out: one line per
# socket that moved bytes: local, peer, pid, in, out (bytes).
# shellcheck disable=SC2016 # awk
BW_AWK='
function val(k,   p) {
	p = index($0, " " k ":")
	if (!p) return -1
	p = substr($0, p + length(k) + 2)
	sub(/[^0-9].*/, "", p)
	return p + 0
}
$0 == "#" { two = 1; next }
/^[^ \t]/ {
	key = $4 " " $5; pid = ""
	if (match($0, /pid=[0-9]+/)) pid = substr($0, RSTART + 4, RLENGTH - 4)
	if (two) { P[key] = pid; if (!(key in S)) { S[key] = 1; N[++n] = key } }
}
/bytes_(received|acked|sent):/ {
	i = val("bytes_received"); o = val("bytes_acked")
	if (o < 0) o = val("bytes_sent")
	if (i < 0) i = 0
	if (o < 0) o = 0
	if (two) { I2[key] = i; O2[key] = o } else { I1[key] = i; O1[key] = o }
}
END {
	for (j = 1; j <= n; j++) {
		key = N[j]; i = I2[key] - I1[key]; o = O2[key] - O1[key]
		# The same pair of ports again, but a new connection: count it from its start.
		if (i < 0 || o < 0) { i = I2[key]; o = O2[key] }
		if (i + o > 0) printf "%s %s %.0f %.0f\n", key, (P[key] == "" ? "-" : P[key]), i, o
	}
}'

# stdin: "nettop -P -L 2 -s 1 -x -J bytes_in,bytes_out": rows "name.pid,in,out," per
# sample, each sample under a header row. Out: "pid in out" for what moved.
# shellcheck disable=SC2016 # awk
NETTOP_AWK='
/bytes_in/ { two++; next }
{
	n = split($0, f, ","); pid = f[1]
	if (!sub(/^.*\./, "", pid) || pid !~ /^[0-9]+$/ || n < 3) next
	if (two < 2) { a[pid] += f[2]; b[pid] += f[3] } else { c[pid] += f[2]; d[pid] += f[3]; s[pid] = 1 }
}
END { for (p in s) { i = c[p] - a[p]; o = d[p] - b[p]; if (i >= 0 && o >= 0 && i + o > 0) printf "%s %.0f %.0f\n", p, i, o } }'

bw_sum() { # stdin: BW_AWK lines -> T|L|port|in|out and T|C|pid|remote|in|out
	local l r pid i o la
	while read -r l r pid i o; do
		pt_hostport "$l"
		la=$PT_P
		pt_hostport "$r"
		[[ $pid == - ]] && pid=""
		printf 'T|L|%s||%s|%s\nT|C|%s|%s|%s|%s\n' "$la" "$i" "$o" "$pid" "$PT_A" "$i" "$o"
	done
}

bw_job() { # [prefix…] : the T lines of a scan
	local p i o
	printf 'T|on\n'
	if [[ $PT_BK == ss ]]; then
		{ "$@" ss -Htinp && printf '#\n' && sleep 1 && "$@" ss -Htinp; } 2>/dev/null | LC_ALL=C awk "$BW_AWK" | bw_sum
	else
		nettop -P -L 2 -s 1 -x -J bytes_in,bytes_out 2>/dev/null | LC_ALL=C awk "$NETTOP_AWK" |
			while read -r p i o; do printf 'T|P|%s||%s|%s\n' "$p" "$i" "$o"; done
	fi
}

bw_add() { # var in out : add to "in out" kept in VAR (a lookup variable of this scan)
	local v=$1 a=0 b=0
	if [[ -n ${!v:-} ]]; then a=${!v% *} b=${!v#* }; else VARS+=" $v"; fi
	printf -v "$v" '%s %s' "$((a + $2))" "$((b + $3))"
}

bw_apply() { # kind a b in out : one T line of the scan
	[[ $1 == on ]] && BW_ON=1 && return 0
	[[ $4 =~ ^[0-9]{1,15}$ && $5 =~ ^[0-9]{1,15}$ ]] || return 0
	case $1 in
	L) safe_key "$2" && bw_add "_TL_$SK" "$4" "$5" ;;
	C)
		safe_key "${2:-x}_$3" && bw_add "_TC_$SK" "$4" "$5"
		safe_key "$3" && bw_add "_TR_$SK" "$4" "$5"
		;;
	P) safe_key "$2" && bw_add "_TP_$SK" "$4" "$5" ;;
	esac
	return 0
}

bw_get() { # lookup-variable -> BI BO (bytes per second, as text; "-" = none), BN (both as a number)
	local v=$1
	BI=- BO=- BN=0
	[[ -n ${!v:-} ]] || return 0
	rate_h "${!v% *}" && BI=$RH
	rate_h "${!v#* }" && BO=$RH
	BN=$((${!v% *} + ${!v#* }))
}

rate_h() { # bytes -> RH
	if (($1 < 1024)); then RH="${1}B"; else
		kb_human "$(($1 / 1024))"
		RH=$KBH
	fi
}

bw_row() { # index : bw_get for that row of sheet 0 or 1
	if ((SHEET == 1)); then
		if ((BYR)); then safe_key "${C_RA[$1]}" && bw_get "_TR_$SK"; else safe_key "${C_PID[$1]:-x}_${C_RA[$1]}" && bw_get "_TC_$SK"; fi
	elif [[ $BK == ss ]]; then
		BI=- BO=- BN=0
		[[ ${P_PROTO[$1]} == udp ]] || bw_get "_TL_${P_PORT[$1]}"
	else
		bw_get "_TP_${P_PID[$1]:-x}"
	fi
}

bw_detail() { # index
	((BW)) || return 0
	if ((! BW_ON)); then
		det_field traffic "measuring…"
		return
	fi
	bw_row "$1"
	local who=""
	((SHEET == 0)) && [[ $BK != ss ]] && who=" (whole program)"
	if ((SHEET == 0)) && [[ ${P_PROTO[$1]} == udp && $BK == ss ]]; then
		det_field traffic "UDP has no counters"
	elif ((BN)); then
		det_field traffic "in $BI/s  out $BO/s$who"
	else
		det_field traffic "nothing moved in that second"
	fi
}

do_traffic() { # M
	need_bk || return
	((SHEET <= 1)) || {
		not_here M "traffic is measured on listening and connections"
		return
	}
	action_busy && return
	if ((BW)); then
		BW=0 BW_ON=0
		build_list
		toast "traffic off" "$DI"
		return
	fi
	bw_ok || {
		toast "$MSG" "$YE"
		return
	}
	BW=1
	bg_stop
	start_scan "traffic over one second, on every refresh — M stops it" quick
}

# --- One row per remote address (w) ------------------------------------------------------
# A row is then its busiest connection row (an index into C_*), so every action
# still knows its process; RM_L has the others.
remotes() { # C_* -> RM_RA RM_N RM_EST RM_CW RM_OTH RM_L, RM_ORD busiest first, _RM_<address>
	local x v n
	local -a bk=()
	RM_RA=() RM_N=() RM_EST=() RM_CW=() RM_OTH=() RM_L=() RM_ORD=()
	for x in ${C_ORD[@]+"${C_ORD[@]}"}; do
		safe_key "${C_RA[$x]}"
		v="_RM_$SK"
		if [[ -z ${!v:-} ]]; then
			printf -v "$v" '%s' "${#RM_RA[@]}"
			VARS+=" $v"
			RM_RA+=("${C_RA[$x]}") RM_N+=(0) RM_EST+=(0) RM_CW+=(0) RM_OTH+=(0) RM_L+=("")
		fi
		n=${!v}
		RM_N[n]=$((RM_N[n] + C_N[x])) RM_EST[n]=$((RM_EST[n] + C_EST[x]))
		RM_CW[n]=$((RM_CW[n] + C_CW[x])) RM_OTH[n]=$((RM_OTH[n] + C_OTH[x]))
		v=${RM_L[$n]%% *}
		if [[ -n $v ]] && ((C_N[x] > C_N[v])); then RM_L[n]="$x ${RM_L[$n]}"; else RM_L[n]+="${RM_L[$n]:+ }$x"; fi
	done
	# By count without a sort: one bucket per count, in the order of the indices.
	for ((x = ${#RM_N[@]} - 1; x >= 0; x--)); do bk[RM_N[x]]+=" $x"; done
	for n in ${bk[@]+"${!bk[@]}"}; do RM_ORD=(${bk[$n]} ${RM_ORD[@]+"${RM_ORD[@]}"}); done
}

remote_of() { # connection index -> RMI
	safe_key "${C_RA[$1]}"
	local v="_RM_$SK"
	RMI=${!v:-0}
}

one_owner() { # 1 (and a toast) when the selected remote row stands for several programs
	((SHEET == 1 && BYR)) && sel_gi || return 0
	remote_of "$GI"
	[[ ${RM_L[$RMI]} == *" "* ]] || return 0
	toast "several programs talk to ${C_RA[$GI]} — w lists them one by one" "$YE"
	return 1
}

do_remotes() { # w
	((SHEET == 1)) || {
		not_here w "counting per remote address works on CONNECTIONS"
		return
	}
	local a="" n
	sel_gi && a=${C_RA[$GI]}
	BYR=$((! BYR))
	build_list
	for ((n = 0; n < COUNT; n++)); do
		[[ ${C_RA[${F_IDX[$n]}]} == "$a" ]] && SEL=$n && break
	done
	if ((BYR)); then toast "one row per remote address, busiest first" "$DI"; else toast "one row per program and address" "$DI"; fi
}

# --- Deny an address: the firewall tool does it, and asks ------------------------------
deny_ok() { # address [full] -> DA ; 1 + MSG. "full" also looks at this machine's addresses (a fork)
	local a=${1#::ffff:} x
	DA=$a MSG="needs lib/net.sh from the toolbox"
	[[ -n ${_NT_LIB_LOADED:-} ]] || return 1
	MSG=""
	if ! nt_ip4 "$a" && ! nt_ip6 "$a"; then
		MSG="$a is not an address the firewall takes"
		return 1
	fi
	pt_scope "$a"
	case $PT_SC in loopback | any)
		MSG="$a is this machine"
		return 1
		;;
	esac
	if ((${NT_SSH_IN:-0})); then
		x=${NT_SSH_FROM#::ffff:}
		x=${x%%%*}
		if [[ -z $x ]]; then
			MSG="you came in over SSH and your own address is not known: denying one could lock you out"
			return 1
		elif [[ $a == "$x" ]] || nt_in_net "$a" "$x"; then
			MSG="$a is your own SSH session"
			return 1
		fi
	fi
	[[ ${2:-} == full ]] || return 0
	while read -r x; do
		[[ -n $x ]] && nt_in_net "$a" "$x" || continue
		MSG="$a is this machine"
		return 1
	done < <(nt_addrs)
	return 0
}

do_deny() { # x
	((SHEET == 1)) || {
		not_here x "denying an address works on CONNECTIONS"
		return
	}
	sel_gi || return
	action_busy && return
	if ! deny_ok "${C_RA[$GI]}" full; then
		toast "$MSG" "$YE"
	elif [[ ! -r $TUI_ROOT/cli.sh || ! -r $TUI_ROOT/tools/firewall/tool.conf ]]; then
		toast "the firewall tool is not installed beside this one" "$YE"
	else
		sheet_host firewall bash "$TUI_ROOT/cli.sh" firewall deny any/any "$DA"
	fi
}

# --- Packet capture (C, nt_cap_* in lib/net.sh) -------------------------------------------
capture_go() { # interface file seconds packets kb filter-word… ; 2 + MSG = wrong input, 1 + MSG = no packet or refused
	local ifc=$1 f=$2 s=$3 n=$4 kb=$5
	shift 5
	case $f in "~/"*) f=$HOME/${f#"~/"} ;; esac
	[[ $f == /* || $f == [A-Za-z]:/* ]] || f=$PWD/$f
	CAP_FILE=$f MSG=""
	if ! nt_cap_plan "$ifc" "$s" "$n" "$kb" "$@"; then
		MSG=$NT_CAP_ERR
	elif [[ -e $f || -L $f ]]; then
		MSG="$f exists already"
	elif [[ ! -d ${f%/*}/ ]]; then
		MSG="no folder ${f%/*}"
	fi
	[[ -z $MSG ]] || return 2
	printf '  %s\n\n  %s%s%s\n\n' "$NT_CAP_SHOW" "$YE" "$NT_CAP_NOTE" "$R"
	MSG="nothing was captured"
	confirm_yes "  Capture into $f? [y/N] " || return 1
	run_shown nt_cap_run "$f" as_root
	((RC)) || return 0
	MSG=$NT_CAP_ERR
	return 1
}

cap_check() { # form check
	local -a v=("$ifc" "$sec" "$pk" "$mb")
	if ! [[ $mb =~ ^[1-9][0-9]{0,2}$ ]]; then
		form_bad mb "1 to 999"
	elif [[ -z ${f// /} ]]; then
		form_bad f "a file name"
	elif nt_cap_plan "${v[0]}" "${v[1]}" "${v[2]}" $((mb * 1024)) "${CAP_FW[@]}"; then
		return 0
	else
		case $NT_CAP_ERR in *time*) form_bad sec "$NT_CAP_ERR" ;; *packet*) form_bad pk "$NT_CAP_ERR" ;; *) form_bad ifc "$NT_CAP_ERR" ;; esac
	fi
	return 1
}

do_capture() { # C : the traffic of the selected port, or with the selected address
	local ifc=any sec=30 pk=10000 mb=10 f t rc sc
	need_bk || return
	action_busy && return
	sel_gi && ((SHEET <= 1)) || {
		not_here C "select a listener or a connection to capture"
		return
	}
	if ! declare -F nt_cap_plan >/dev/null || ! nt_cap_plan lo 1 1 1; then
		toast "${NT_CAP_ERR:-needs lib/net.sh from the toolbox}" "$YE"
		return
	fi
	if ((SHEET == 0)); then
		CAP_FW=("${P_PROTO[$GI]}" port "${P_PORT[$GI]}")
		sc=${P_SC[$GI]} t="port-${P_PORT[$GI]}"
	else
		CAP_FW=(host "${C_RA[$GI]#::ffff:}")
		pt_scope "${C_RA[$GI]}"
		sc=$PT_SC t="host-${C_RA[$GI]//[^0-9A-Fa-f]/-}"
	fi
	if [[ $sc == loopback ]]; then
		ifc=lo
		[[ $BK == lsof ]] && ifc=lo0
	fi
	now_text f
	f="~/capture-$t-${f//[^0-9]/}.pcap"
	term_open "Capture — ${CAP_FW[*]}"
	form_new
	form_add ifc interface text "$ifc" "any = all of them"
	form_add sec "at most seconds" text "$sec"
	form_add pk "at most packets" text "$pk"
	form_add mb "at most MB" text "$mb"
	form_add f "into file" text "$f"
	form_note "$NT_CAP_NOTE"
	if ! form_run Capture cap_check; then
		term_close "nothing was captured"
		return
	fi
	capture_go "$ifc" "$f" "$sec" "$pk" $((mb * 1024)) "${CAP_FW[@]}"
	rc=$?
	if ((rc)); then
		term_close "$MSG" "$YE"
	elif [[ -n $GATE ]]; then
		term_close "" ""
	else
		rate_h "$NT_CAP_BYTES"
		GATE_READ=1
		if confirm_yes "  Look at it now? [y/N] "; then page "${NT_FOR_CMD[5]}" -nn -r "$CAP_FILE"; fi
		GATE_READ=0
		term_close "✔ $RH in $CAP_FILE" "$GR"
	fi
}

# --- What usually runs on a port ------------------------------------------------------------
port_usual() { # port -> PU, "" when nothing is known
	PU=""
	case $1 in
	20 | 21) PU="FTP file transfer, unencrypted (vsftpd, proftpd)" ;;
	22) PU="SSH: remote shell and file copy (sshd)" ;;
	23) PU="Telnet: a remote shell without encryption; old devices" ;;
	25) PU="SMTP: mail between servers (Postfix, Exim)" ;;
	53) PU="DNS (systemd-resolved, dnsmasq, BIND, Unbound)" ;;
	67 | 68) PU="DHCP: hands out addresses; the client listens on 68" ;;
	69) PU="TFTP: boot files for network devices" ;;
	80) PU="HTTP: a web server or reverse proxy, often only redirecting to 443" ;;
	88) PU="Kerberos logins (Active Directory, FreeIPA)" ;;
	110 | 995) PU="POP3: fetching mail (Dovecot)" ;;
	111) PU="rpcbind: needed by NFS version 3" ;;
	123) PU="NTP: the clock (chrony, ntpd)" ;;
	135) PU="Windows RPC endpoint mapper; always there on Windows" ;;
	137 | 138 | 139 | 445) PU="Windows file sharing (SMB, Samba)" ;;
	143 | 993) PU="IMAP: reading mail (Dovecot)" ;;
	161) PU="SNMP: monitoring of devices" ;;
	389 | 636) PU="LDAP directory (OpenLDAP, Active Directory)" ;;
	443) PU="HTTPS: a web server or reverse proxy; UDP 443 is HTTP/3" ;;
	465 | 587) PU="SMTP for mail programs that log in" ;;
	500 | 4500) PU="IPsec VPN key exchange" ;;
	514) PU="syslog from other machines (rsyslog)" ;;
	631) PU="CUPS printing; normally local only" ;;
	853) PU="DNS over TLS" ;;
	873) PU="rsync daemon, unencrypted" ;;
	1194) PU="OpenVPN" ;;
	1433) PU="Microsoft SQL Server" ;;
	1521) PU="Oracle database listener" ;;
	1883 | 8883) PU="MQTT messages of devices (Mosquitto)" ;;
	2049) PU="NFS file shares" ;;
	2375) PU="the Docker API without a password: whoever reaches it owns the machine" ;;
	2376) PU="the Docker API over TLS" ;;
	2379 | 2380) PU="etcd, the store of a Kubernetes cluster" ;;
	3000) PU="a development server (Node, Rails) or Grafana" ;;
	3306 | 33060) PU="MySQL or MariaDB" ;;
	3389) PU="Remote Desktop (Windows, xrdp)" ;;
	4369) PU="Erlang port mapper (RabbitMQ, CouchDB)" ;;
	4222) PU="NATS messages" ;;
	5000) PU="a development server (Flask), a Docker registry, or AirPlay on macOS" ;;
	5040 | 7680) PU="a Windows service (connected devices, update delivery)" ;;
	5173) PU="the Vite development server" ;;
	5353) PU="mDNS: finding devices on the local network (Avahi, Bonjour, browsers)" ;;
	5355) PU="LLMNR: names on the local network (systemd-resolved, Windows)" ;;
	5432) PU="PostgreSQL" ;;
	5672 | 15672) PU="RabbitMQ (15672 is its web page)" ;;
	5900 | 5901) PU="VNC screen sharing" ;;
	5984) PU="CouchDB" ;;
	6379) PU="Redis or Valkey; has no password by default" ;;
	6443) PU="the Kubernetes API server" ;;
	8080 | 8000 | 8888) PU="a second web server, an application server or a development server" ;;
	8086) PU="InfluxDB" ;;
	8443) PU="HTTPS of an admin page or application server" ;;
	9000) PU="php-fpm, MinIO, Portainer or SonarQube" ;;
	9042) PU="Cassandra" ;;
	9090) PU="Prometheus, or the Cockpit web console" ;;
	9092) PU="Kafka" ;;
	9100) PU="Prometheus node exporter (or a network printer)" ;;
	9200 | 9300) PU="Elasticsearch or OpenSearch; 9300 is between its nodes" ;;
	10250) PU="the Kubernetes kubelet" ;;
	11211) PU="memcached; has no password" ;;
	11434) PU="Ollama, local language models; has no password" ;;
	27017 | 27018) PU="MongoDB" ;;
	32400) PU="Plex media server" ;;
	41641) PU="Tailscale" ;;
	51820) PU="WireGuard VPN" ;;
	esac
}

# --- Job control ----------------------------------------------------------------
start_scan() { # [toast when finished] [full|quick]
	SCAN_DONE_MSG=${1:-}
	local mode=${2:-full}
	if ((BW)); then BUSY_MSG="measuring for a second…"; elif [[ $mode == quick ]]; then BUSY_MSG="live"; else BUSY_MSG="reading sockets…"; fi
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	prog_begin
	bg_start scan_job "$mode" && return 0
	JOB=""
	scan_apply <<EOF
$(scan_job "$mode")
EOF
	prog_end
	LOADED=1
	LAST_SCAN=$SECONDS
	build_list
}

start_probe() { # target…
	[[ $# -gt 0 ]] || return 0
	BUSY_MSG="checking $# port(s)…"
	JOB=probe
	toast "" ""
	bg_start probe_job "$@" || {
		JOB=""
		toast "cannot start a background job" "$RE"
	}
}

sel_key() { # -> SK2, the selection's identity (kept across rescans)
	SK2=""
	sel_gi || return 1
	case $SHEET in
	0) SK2="${P_PROTO[$GI]}/${P_PORT[$GI]}/${P_PID[$GI]}" ;;
	1) if ((BYR)); then SK2="/${C_RA[$GI]}"; else SK2="${C_PID[$GI]}/${C_RA[$GI]}"; fi ;;
	2) SK2=${W_TGT[$GI]} ;;
	3)
		df_row "$GI"
		SK2="$DF_PR/$DF_PO"
		;;
	esac
}

restore_sel() { # key : select the row with that identity again
	local k=$1 r i
	[[ -n $k ]] || return 0
	for ((r = 0; r < COUNT; r++)); do
		i=${F_IDX[$r]}
		case $SHEET in
		0) [[ "${P_PROTO[$i]}/${P_PORT[$i]}/${P_PID[$i]}" == "$k" ]] ;;
		1) if ((BYR)); then [[ "/${C_RA[$i]}" == "$k" ]]; else [[ "${C_PID[$i]}/${C_RA[$i]}" == "$k" ]]; fi ;;
		3) df_row "$i" && [[ "$DF_PR/$DF_PO" == "$k" ]] ;;
		*) [[ ${W_TGT[$i]} == "$k" ]] ;;
		esac && {
			SEL=$r
			return 0
		}
	done
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j k
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	prog_end
	sel_key
	k=$SK2
	case $j in
	scan)
		LOADED=1
		LAST_SCAN=$SECONDS
		base_load # another copy of this tool, or you, may have changed it
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			load_watch
			build_list
			restore_sel "$k"
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			build_list
			toast "could not read the socket table — press r to retry" "$RE"
		fi
		;;
	probe)
		if ((rc == 0)); then
			state_open
			probe_apply <"$BG_OUT"
			save_state
		fi
		build_list
		restore_sel "$k"
		probe_toast
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

PROBE_FOCUS="" # the target a single check was for (its result becomes the toast)
probe_toast() {
	local o=0 c=0 tmo=0 i
	if [[ -n $PROBE_FOCUS ]] && res_of "$PROBE_FOCUS"; then
		case ${R_RES[$RI]} in
		open) toast "✔ $PROBE_FOCUS open${R_MS[$RI]:+ (${R_MS[$RI]} ms)}" "$GR" ;;
		timeout) toast "$PROBE_FOCUS: no answer within 3 s" "$YE" ;;
		*) toast "✖ $PROBE_FOCUS closed (refused or unreachable)" "$RE" ;;
		esac
		PROBE_FOCUS=""
		return
	fi
	for ((i = 0; i < ${#R_RES[@]}; i++)); do
		case ${R_RES[$i]} in open) o=$((o + 1)) ;; timeout) tmo=$((tmo + 1)) ;; *) c=$((c + 1)) ;; esac
	done
	if ((c + tmo)); then
		toast "checked: $o open · $c closed · $tmo no answer" "$YE"
	else
		toast "✔ checked: all $o open" "$GR"
	fi
}

sheet_idle() { # auto-refresh: a quiet rescan every AUTO seconds (lib idle tick)
	((AUTO > 0 && SHEET <= 1)) || return 1
	((HELP || SETTINGS || SEARCHING)) && return 1
	[[ -z $JOB && $BK != none ]] || return 1
	((SECONDS - LAST_SCAN >= AUTO)) || return 1
	start_scan "" quick
	return 0
}

# --- Lists ------------------------------------------------------------------
l_state() { # listener index -> SS / SC2
	local i=$1
	case ${P_SC[$i]} in
	loopback) SS=local SC2=g ;;
	lan) SS=lan SC2=g ;;
	public) SS=public SC2=g ;;
	*) SS="all ifaces" SC2=g ;;
	esac
	if [[ ${P_SC[$i]} != loopback ]]; then
		pt_risk "${P_PORT[$i]}"
		case $PT_RK in
		1) SS=exposed SC2=y ;;
		2) SS=exposed SC2=r ;;
		esac
	fi
	return 0
}

l_flag() { # listener index : l_state, and what the baseline says when the port is not exposed anyway
	l_state "$1"
	case ${P_DF[$1]:-} in
	wider) [[ $SC2 == r ]] || SS=wider SC2=y ;;
	new) [[ $SS == exposed ]] || SS=new SC2=y ;;
	owner) [[ $SS == exposed ]] || SS="new owner" SC2=y ;;
	esac
	return 0
}

d_state() { # baseline row -> SS / SC2
	case ${DF_K[$1]} in
	new) SS=new SC2=y ;;
	wider) SS=wider SC2=y ;;
	owner) SS="new owner" SC2=y ;;
	gone) SS=gone SC2=y ;;
	*) SS=expected SC2=g ;;
	esac
	df_row "$1"
	[[ $DF_LV == crit ]] && SC2=r
	return 0
}

c_state() { # connection index -> SS / SC2
	local i=$1
	if ((BYR)); then
		remote_of "$i"
		SC2=g
		((RM_CW[RMI] > 0 || RM_EST[RMI] == 0)) && SC2=y
		SS="${RM_N[$RMI]} conn"
		return 0
	fi
	if ((C_CW[i] > 0)); then
		SS="${C_CW[$i]} cl-wait" SC2=y
	elif ((C_EST[i] > 0)); then
		SS="${C_N[$i]} est" SC2=g
	else
		case ${C_ST[$i]} in
		SYN_SENT) SS=connecting ;;
		SYN_RECV) SS=accepting ;;
		FIN_WAIT) SS="${C_N[$i]} fin-wait" ;;
		LAST_ACK | CLOSING | CLOSED) SS="${C_N[$i]} closing" ;;
		*) SS="${C_N[$i]} other" ;;
		esac
		SC2=y
	fi
	((${#SS} > 10)) && SS="${C_N[$i]} conn"
	return 0
}

w_state() { # watch index -> SS / SC2
	local i=$1
	if ((W_LOC[i])); then
		if listener_of "${W_PORT[$i]}"; then
			SS=listening SC2=g
		else
			SS=free SC2=d
		fi
		return 0
	fi
	SS="…" SC2=d
	if res_of "${W_TGT[$i]}"; then
		case ${R_RES[$RI]} in
		open) SS=open SC2=g ;;
		timeout) SS=timeout SC2=y ;;
		*) SS=closed SC2=r ;;
		esac
	fi
	return 0
}

short_name() { # name -> SN (".exe" dropped, "?" when unknown)
	SN=${1%.exe}
	SN=${SN%.EXE}
	[[ -n $SN ]] || SN="?"
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0)
		COLH=("PORT PROCESS" STATE PROTO)
		((BW)) && COLH+=(IN/S:7:r OUT/S:7:r)
		COLH+=(PID:7:r ADDRESS:24 CLIENTS:7:r SERVICE:26 USER:18)
		;;
	1)
		COLH=("PROCESS / REMOTE" STATE PORT)
		((BYR)) && COLH=(REMOTE STATE PORT)
		((BW)) && COLH+=(IN/S:7:r OUT/S:7:r)
		if ((BYR)); then COLH+=(CONNS:5:r PROGRAMS:24 "LOCAL PORT:12" SCOPE:8); else COLH+=(PID:7:r CONNS:5:r "LOCAL PORT:12" SERVICE:14 USER:18); fi
		;;
	2) COLH=(TARGET STATE WHERE SERVICE:16 TIME:7:r CHECKED:8:r SINCE:7:r) ;;
	3) COLH=("PORT PROGRAM" STATE PROTO "NOW:24" "BASELINE:24" "WAS:20") ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 v oi a s=""
	ROWC=()
	if ((BW && SHEET <= 1)); then
		bw_row "$i"
		ROWC=("$BI" "$BO")
	fi
	case $SHEET in
	0)
		v="_PO_${P_PID[i]:-x}"
		oi=${!v:-}
		a=${P_USER[i]}
		[[ -n $oi ]] && a=${O_USER[oi]:-$a} s=${O_UNIT[oi]}
		# What it serves: the container, the unit or service, else the port's usual name.
		v="_PK_${P_PROTO[i]}_${P_PORT[i]}"
		[[ -n ${!v:-} ]] && s=${K_NAME[${!v}]}
		[[ -n $s ]] || s=${P_SVC[i]}
		[[ -n $s ]] || { pt_wellknown "${P_PORT[i]}" && s=$PT_WK; }
		v=$((P_EST[i] + P_CW[i] + P_OTH[i]))
		((v)) || v=-
		ROWC+=("${P_PID[i]:--}" "${P_ADDRS[i]# }" "$v" "${s# }" "$a")
		;;
	1)
		if ((BYR)); then
			remote_names "$i"
			pt_scope "${C_RA[i]}"
			ROWC+=("${RM_N[RMI]}" "$RMP" "$RML" "$PT_SC")
			return
		fi
		s=${C_RPS[i]# }
		pt_wellknown "${s%% *}"
		ROWC+=("${C_PID[i]:--}" "${C_N[i]}" "${C_LPS[i]# }" "$PT_WK" "${C_USER[i]}")
		;;
	2)
		a="" v=""
		pt_wellknown "${W_PORT[i]}"
		if res_of "${W_TGT[i]}"; then
			[[ -n ${R_MS[RI]} ]] && v="${R_MS[RI]}ms"
			ago_of "${R_AT[RI]}"
			a=$AGO
			ago_of "${R_SINCE[RI]}"
			s=$AGO
		fi
		ROWC=("$PT_WK" "$v" "$a" "$s")
		;;
	3)
		v=${DF_BL[i]} s=${DF_GC[i]}
		oi="" a=""
		((s >= 0)) && oi=${GC_ADDR[s]}
		((v >= 0)) && a=${BL_ADDR[v]}
		s=""
		[[ ${DF_K[i]} == owner ]] && s=${BL_NM[v]}
		ROWC=("${oi:--}" "${a:--}" "$s")
		;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i nm aux hay oi v nocase=0 nl=0 nc=0
	for i in ${P_ORD[@]+"${P_ORD[@]}"}; do
		((HIDE_LO)) && [[ ${P_SC[$i]} == loopback ]] && continue
		nl=$((nl + 1))
	done
	for i in ${C_ORD[@]+"${C_ORD[@]}"}; do
		pt_scope "${C_RA[$i]}"
		((HIDE_LO)) && [[ $PT_SC == loopback ]] && continue
		nc=$((nc + 1))
	done
	if ((BYR)); then
		nc=0
		for i in ${RM_ORD[@]+"${RM_ORD[@]}"}; do
			pt_scope "${RM_RA[$i]}"
			((HIDE_LO)) && [[ $PT_SC == loopback ]] || nc=$((nc + 1))
		done
	fi
	CNT=("$nl" "$nc" "${#W_TGT[@]}" "${#DF_K[@]}")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if [[ $BK != none && $BK != pending ]] || ((SHEET == 2)); then
		case $SHEET in
		0)
			for i in ${P_ORD[@]+"${P_ORD[@]}"}; do
				((HIDE_LO)) && [[ ${P_SC[$i]} == loopback ]] && continue
				l_flag "$i"
				short_name "${P_NAME[$i]}"
				printf -v nm '%5s  %s' "${P_PORT[$i]}" "$SN"
				aux=${P_PROTO[$i]}
				[[ ${P_FAM[$i]} == 6 ]] && aux+=6
				pt_wellknown "${P_PORT[$i]}"
				hay="${P_PORT[$i]} ${P_PROTO[$i]} ${P_NAME[$i]} ${P_ADDRS[$i]} ${P_PID[$i]} ${P_USER[$i]} ${P_SVC[$i]} $PT_WK $SS"
				v="_PO_${P_PID[$i]:-x}"
				oi=${!v:-}
				[[ -n $oi ]] && hay+=" ${O_USER[$oi]} ${O_UNIT[$oi]} ${O_CMD[$oi]}"
				v="_PK_${P_PROTO[$i]}_${P_PORT[$i]}"
				[[ -n ${!v:-} ]] && hay+=" ${K_NAME[${!v}]} docker"
				add_row "$i" "$nm" "$SS" "$SC2" "$aux" "$hay"
			done
			;;
		1)
			if ((BYR)); then
				for v in ${RM_ORD[@]+"${RM_ORD[@]}"}; do
					i=${RM_L[$v]%% *}
					pt_scope "${C_RA[$i]}"
					((HIDE_LO)) && [[ $PT_SC == loopback ]] && continue
					remote_names "$i"
					c_state "$i"
					aux=${C_RPS[$i]# }
					[[ $aux == *" "* || ${RM_L[$v]} == *" "* ]] && aux="${aux%% *}+"
					add_row "$i" "${C_RA[$i]}" "$SS" "$SC2" "$aux" "${C_RA[$i]} $RMP $RML $SS"
				done
			else for i in ${C_ORD[@]+"${C_ORD[@]}"}; do
				pt_scope "${C_RA[$i]}"
				((HIDE_LO)) && [[ $PT_SC == loopback ]] && continue
				c_state "$i"
				short_name "${C_NAME[$i]}"
				nm="$SN → ${C_RA[$i]}"
				aux=${C_RPS[$i]# }
				[[ $aux == *" "* ]] && aux="${aux%% *}+"
				add_row "$i" "$nm" "$SS" "$SC2" "$aux" \
					"${C_NAME[$i]} ${C_PID[$i]} ${C_RA[$i]} ${C_RPS[$i]} ${C_LPS[$i]} ${C_USER[$i]} $SS"
			done; fi
			;;
		2)
			for ((i = 0; i < ${#W_TGT[@]}; i++)); do
				w_state "$i"
				nm=${W_TGT[$i]}
				((W_LOC[i])) && printf -v nm '%5s' "${W_PORT[$i]}"
				[[ -n ${W_LBL[$i]} ]] && nm+="  ${W_LBL[$i]}"
				aux=remote
				((W_LOC[i])) && aux=local
				add_row "$i" "$nm" "$SS" "$SC2" "$aux" "${W_TGT[$i]} ${W_LBL[$i]} $SS $aux"
			done
			;;
		3)
			for ((i = 0; i < ${#DF_K[@]}; i++)); do
				d_state "$i"
				short_name "$DF_NM"
				printf -v nm '%5s  %s' "$DF_PO" "$SN"
				add_row "$i" "$nm" "$SS" "$SC2" "$DF_PR" "$DF_PO $DF_PR $DF_NM $SS $DF_TXT"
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

# --- Details ----------------------------------------------------------------
bk_label() { # -> BKL
	case $BK in
	win) BKL="netstat -ano" ;;
	ss) BKL="ss" ;;
	netstat) BKL="netstat" ;;
	lsof) BKL="lsof" ;;
	*) BKL=$BK ;;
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
		((SHEET == 2)) || return
		;;
	esac
	if ! sel_gi; then
		PRIM=refresh
		((SHEET == 2)) && PRIM="watch a port"
		((SHEET == 3 && ! BASE_ON)) && PRIM="save a baseline"
		return
	fi
	case $SHEET in
	0) PRIM=actions ;;
	1) PRIM=details ;;
	2) PRIM="check now" ;;
	3) if [[ ${DF_K[$GI]} == same ]]; then PRIM="nothing to do"; else PRIM="accept it"; fi ;;
	esac
}

det_missing() {
	DL=()
	if [[ $BK == pending ]]; then
		det_head "reading sockets"
		DL+=("${DI}…${R}")
		return
	fi
	det_head "no socket table"
	DL+=("${RE}${BK_NOTE:-no ss, netstat or lsof found}${R}")
	DL+=("")
	dl_wrap "$TX" "Install iproute2 (ss), net-tools (netstat) or lsof, then press r. The CHECK sheet still works."
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		return
	fi
	case $SHEET in
	0)
		DL+=("${DI}nothing is listening${R}")
		DL+=("")
		if ((HIDE_LO)); then
			dl_wrap "$TX" "Loopback-only listeners are hidden — p shows them."
		elif ! pt_on_win && ((! ADMIN)); then
			dl_wrap "$TX" "Other users' sockets are only visible to root — S rescans with sudo."
		fi
		;;
	1)
		DL+=("${DI}no open connections${R}")
		;;
	2)
		DL+=("${DI}no watched ports${R}")
		DL+=("")
		dl_wrap "$TX" "Watch a local port (is my dev server up? is 5432 free?) or a remote host:port (can I reach the database?). Remote checks only run when you ask: Enter or R."
		DL+=("")
		dl_keys "i|watch a port" "f|find a free port"
		;;
	3)
		if [[ -n $BASE_LOST ]]; then
			dl_wrap "$YE" "$BASE_LOST."
			DL+=("")
			dl_keys "S|as root" "B|save again"
			return
		fi
		DL+=("${DI}no baseline saved${R}")
		DL+=("")
		dl_wrap "$TX" "B remembers what listens now. From then on this sheet, the LISTENING sheet and --check show a port that is new, gone, reachable from further away, or held by another program."
		DL+=("")
		dl_keys "B|save a baseline"
		;;
	esac
}

det_owner() { # pid name user [listener index] : process, owner and service rows
	local pid=$1 name=$2 user=$3 me=${4:--1} v oi x ls=""
	det_sub "owner"
	det_field process "${name:-? (S: rescan as root)}"
	det_field pid "${pid:--}"
	v="_PO_${pid:-x}"
	oi=${!v:-}
	if [[ -n $oi ]]; then
		det_field user "${O_USER[$oi]:-${user:--}}"
		det_field uptime "${O_ET[$oi]:--}"
		[[ -n ${O_UNIT[$oi]} ]] && det_field unit "${O_UNIT[$oi]}"
		det_long command "${O_CMD[$oi]}" 6
	elif [[ -n $user ]]; then
		det_field user "$user"
	fi
	# Every other port the same process listens on (listeners are few).
	if [[ -n $pid ]]; then
		for x in ${P_ORD[@]+"${P_ORD[@]}"}; do
			((x == me)) && continue
			[[ ${P_PID[$x]} == "$pid" ]] && ls+="${ls:+ }${P_PORT[$x]}/${P_PROTO[$x]}"
		done
		v=listens
		((me >= 0)) && v="also on"
		[[ -n $ls ]] && det_list "$v" "$ls" " "
	fi
}

conn_states() { # established close-wait other other-word : a state stack (one state: a row)
	local n=0
	(($1 > 0)) && n=$((n + 1))
	(($2 > 0)) && n=$((n + 1))
	(($3 > 0)) && n=$((n + 1))
	if ((n > 1)); then
		det_stack states "established|$1|g|$1" "close-wait|$2|y|$2" "$4|$3|d|$3"
	elif (($1 > 0)); then
		det_field states "$1 established"
	elif (($2 > 0)); then
		det_field states "$2 close-wait"
	elif (($3 > 0)); then
		det_field states "$3 $4"
	fi
}

jump_to() { # listener index -> JT : its container's tool, else the firewall for the port
	local v
	JT=""
	((SHEET == 0)) || return 0
	v="_PK_${P_PROTO[$1]}_${P_PORT[$1]}"
	if [[ -n ${!v:-} ]]; then JT=docker; else JT=firewall; fi
}

det_listen() {
	local i=$1 v k sc fam
	l_flag "$i"
	pt_wellknown "${P_PORT[$i]}"
	det_head "${P_PORT[$i]}/${P_PROTO[$i]}${PT_WK:+ · $PT_WK}"
	det_state "$SC2" "$SS"
	port_usual "${P_PORT[$i]}"
	[[ -n $PU ]] && det_long usually "$PU" 3
	case ${P_DF[$i]:-} in
	new) dl_wrap "$YE" "Not in the baseline: the BASELINE sheet accepts it." ;;
	wider) dl_wrap "$YE" "Reachable from further away than in the baseline." ;;
	owner) dl_wrap "$YE" "The baseline has another program on this port." ;;
	esac
	det_owner "${P_PID[$i]}" "${P_NAME[$i]}" "${P_USER[$i]}" "$i"
	det_sub "socket"
	[[ -n ${P_SVC[$i]} ]] && det_list service "${P_SVC[$i]}" " "
	v="_PK_${P_PROTO[$i]}_${P_PORT[$i]}"
	if [[ -n ${!v:-} ]]; then
		k=${!v}
		det_field docker "${K_NAME[$k]} → ${K_CPORT[$k]}"
	fi
	det_list bind "${P_ADDRS[$i]}" " "
	case ${P_FAM[$i]} in 46) fam="IPv4 + IPv6" ;; 6) fam=IPv6 ;; *) fam=IPv4 ;; esac
	det_field family "$fam"
	bw_detail "$i"
	if ((P_CL[i] > 0)); then
		# Its clients right now (TIME_WAIT is not in the table): states,
		# then the busiest remote addresses.
		det_sub "clients · ${P_CL[$i]}"
		conn_states "${P_EST[$i]:-0}" "${P_CW[$i]:-0}" "${P_OTH[$i]:-0}" other
		local -a bars=()
		for k in ${P_TOPR[$i]:-}; do bars+=("${RR_RA[$k]}|${RR_N[$k]}|${RR_N[$k]}"); done
		if ((${#bars[@]} > 1)); then
			det_bars 0 "${bars[@]}"
		elif ((${#bars[@]})); then
			det_field remote "${RR_RA[${P_TOPR[$i]}]}"
		fi
	fi
	sc=${P_SC[$i]}
	l_state "$i" # without the baseline's word
	if [[ $SS != exposed ]]; then
		:
	elif [[ $SC2 == r ]]; then
		dl_wrap "$RE" "${PT_WK:-This port} is reachable from the network and has no authentication by default — bind it to 127.0.0.1 or firewall it."
	elif [[ $SC2 == y ]]; then
		dl_wrap "$YE" "${PT_WK:-This service} listens on ${sc/any/every interface}; it is usually local-only — bind it to 127.0.0.1 or firewall it."
	fi
	if [[ -z ${P_PID[$i]} ]] && ! pt_on_win && ((! ADMIN)); then
		dl_wrap "$YE" "The owner is another user's process — S rescans with sudo."
	fi
	l_flag "$i"
	cta_mark
	dl_cta "$SC2" "$SS" "actions"
	jump_to "$i"
	dl_keys "K|kill" "t|stop owner" "v|view" "i|watch" "M|traffic" "C|capture" "O|open $JT"
}

remote_names() { # connection index -> RMI, RMP (its programs), RML (their local ports)
	local x p
	remote_of "$1"
	RMP="" RML=""
	for x in ${RM_L[$RMI]}; do
		short_name "${C_NAME[$x]}"
		[[ ", $RMP, " == *", $SN, "* ]] || RMP+="${RMP:+, }$SN"
		for p in ${C_LPS[$x]}; do [[ " $RML " == *" $p "* ]] || RML+="${RML:+ }$p"; done
	done
}

det_remote() { # connection index : everything this address has open here
	local i=$1 x
	local -a bars=()
	remote_names "$i"
	c_state "$i"
	pt_scope "${C_RA[$i]}"
	det_head "${C_RA[$i]}"
	det_state "$SC2" "$SS"
	det_field scope "$PT_SC"
	det_field programs "$RMP"
	det_list "l-port" "$RML" " "
	bw_detail "$i"
	det_sub "connections · ${RM_N[$RMI]}"
	conn_states "${RM_EST[$RMI]}" "${RM_CW[$RMI]}" "${RM_OTH[$RMI]}" other
	for x in ${RM_L[$RMI]}; do
		((${#bars[@]} < 8)) || break
		short_name "${C_NAME[$x]}"
		bars+=("$SN|${C_N[$x]}|${C_N[$x]}")
	done
	((${#bars[@]} > 1)) && det_bars 0 "${bars[@]}"
	cta_mark
	dl_cta "$SC2" "$SS" "details"
	if deny_ok "${C_RA[$i]}"; then dl_keys "x|deny this address" "w|per program" "C|capture"; else dl_keys "w|per program" "C|capture"; fi
}

det_conn() {
	local i=$1 v
	if ((BYR)); then
		det_remote "$i"
		return
	fi
	c_state "$i"
	short_name "${C_NAME[$i]}"
	det_head "$SN → ${C_RA[$i]}"
	det_state "$SC2" "$SS"
	det_owner "${C_PID[$i]}" "${C_NAME[$i]}" "${C_USER[$i]}"
	det_sub "socket"
	pt_scope "${C_RA[$i]}"
	det_field remote "${C_RA[$i]} ($PT_SC)"
	pt_wellknown "${C_RPS[$i]# }"
	det_list "r-port" "${C_RPS[$i]# }" " "
	[[ -n $PT_WK ]] && det_field service "$PT_WK"
	det_list "l-port" "${C_LPS[$i]# }" " "
	bw_detail "$i"
	remote_of "$i"
	((RM_N[RMI] > C_N[i])) && det_field "in total" "${RM_N[$RMI]} from this address (w)"
	det_sub "connections · ${C_N[$i]}"
	case ${C_ST[$i]} in
	SYN_SENT) v=syn-sent ;;
	SYN_RECV) v=syn-recv ;;
	FIN_WAIT) v=fin-wait ;;
	LAST_ACK) v=last-ack ;;
	CLOSING | CLOSED) v=closing ;;
	*) v=other ;;
	esac
	conn_states "${C_EST[$i]}" "${C_CW[$i]}" "${C_OTH[$i]}" "$v"
	((C_CW[i] > 0)) && dl_wrap "$YE" "close-wait: the remote side closed and this process has not — a sign of a connection leak when it keeps growing."
	# This process's busiest remotes (cached per scan), this one in the accent.
	local x on=0
	local -a bars=()
	safe_key "${C_PID[$i]:-x}"
	v="_PQT_$SK"
	for x in ${!v:-}; do
		if ((x == i)); then
			bars+=("${C_RA[$x]}|${C_N[$x]}|${C_N[$x]}|a")
			on=1
		else
			bars+=("${C_RA[$x]}|${C_N[$x]}|${C_N[$x]}")
		fi
	done
	((on)) || bars+=("${C_RA[$i]}|${C_N[$i]}|${C_N[$i]}|a")
	if ((${#bars[@]} > 1)); then
		det_sub "busiest remotes of $SN"
		det_bars 0 "${bars[@]}"
	fi
	cta_mark
	dl_cta "$SC2" "$SS" "details"
	if deny_ok "${C_RA[$i]}"; then
		dl_keys "v|view + reverse DNS" "K|kill" "t|stop owner" "x|deny this address" "w|per address" "C|capture"
	else dl_keys "v|view + reverse DNS" "K|kill" "t|stop owner" "w|per address" "C|capture"; fi
}

det_history() { # index of R_* : since when, the samples, the times it was down
	local i=$1 h=${R_HIST[$1]} n u e at from="" k=0
	local -a ev downs=()
	n=${#h}
	((n > 0)) || return 0
	det_sub "history"
	ago_of "${R_SINCE[$i]}"
	u=up
	[[ ${h: -1} == d ]] && u=down
	e=" or more"
	[[ -n ${R_EV[$i]} ]] && e=""
	det_field "$u for" "$AGO$e"
	u=${h//d/}
	e=${h//u/g}
	det_strip checks "${e//d/r}" "$((${#u} * 100 / n))% up"
	read -r -a ev <<<"${R_EV[$i]}"
	for e in ${ev[@]+"${ev[@]}"}; do
		at=${e%:*}
		if [[ $e == *:d ]]; then
			from=$at
		elif [[ -n $from ]]; then
			span_of "$((at - from))"
			u=$AGO
			ago_of "$at"
			downs+=("down for $u, back $AGO ago")
			from=""
		fi
	done
	if [[ -n $from ]]; then
		ago_of "$from"
		downs+=("down since $AGO ago")
	fi
	((${#downs[@]})) || return 0
	det_sub "outages · ${#downs[@]}"
	for ((n = ${#downs[@]} - 1; n >= 0 && k < 8; n--, k++)); do dl_wrap "$TX" "${downs[$n]}"; done
}

det_base() { # baseline row
	local i=$1 b=${DF_BL[$1]} g=${DF_GC[$1]} c
	d_state "$i"
	c=$TX
	[[ $SC2 == r ]] && c=$RE
	[[ $SC2 == y ]] && c=$YE
	det_head "$DF_PO/$DF_PR"
	det_state "$SC2" "$SS"
	[[ ${DF_K[$i]} == same ]] || dl_wrap "$c" "$DF_TXT."
	port_usual "$DF_PO"
	[[ -n $PU ]] && det_long usually "$PU" 3
	if ((g >= 0)); then
		det_sub "now"
		det_field program "${GC_NM[$g]:-? (S: rescan as root)}"
		det_list bind "${GC_ADDR[$g]}" " "
	fi
	if ((b >= 0)); then
		ago_of "$BASE_AT"
		det_sub "baseline · $AGO old"
		det_field program "${BL_NM[$b]:-not known}"
		((g >= 0 && BL_PORT[b] != DF_PO)) && det_field port "${BL_PORT[$b]} (changes at every start)"
		det_list bind "${BL_ADDR[$b]}" " "
	fi
	cta_mark
	prim_label
	if [[ ${DF_K[$i]} == same ]]; then dl_keys "B|save again" "N|background check"; else
		dl_cta "$SC2" "$SS" "accept it"
		dl_keys "B|accept everything" "N|background check"
	fi
}

det_watch() {
	local i=$1
	w_state "$i"
	det_head "${W_TGT[$i]}"
	det_state "$SC2" "$SS"
	[[ -n ${W_LBL[$i]} ]] && det_field label "${W_LBL[$i]}"
	pt_wellknown "${W_PORT[$i]}"
	[[ -n $PT_WK ]] && det_field service "$PT_WK"
	if ((W_LOC[i])); then
		det_field where "this machine"
		if listener_of "${W_PORT[$i]}"; then
			det_owner "${P_PID[$LI]}" "${P_NAME[$LI]}" "${P_USER[$LI]}"
			l_state "$LI"
			det_field scope "$SS"
		else
			dl_wrap "$TX" "Nothing listens on ${W_PORT[$i]} — it is free right now."
		fi
	else
		det_field host "${W_HOST[$i]}"
	fi
	if res_of "${W_TGT[$i]}"; then
		det_field probe "${R_RES[$RI]}${R_MS[$RI]:+ · ${R_MS[$RI]} ms}"
		ago_of "${R_AT[$RI]}"
		det_field checked "$AGO ago"
		det_history "$RI"
	elif ((! W_LOC[i])); then
		dl_wrap "$DI" "Not checked yet — Enter connects once (3 s timeout)."
	fi
	cta_mark
	dl_cta "$SC2" "$SS" "check now"
	dl_keys "R|check all" "i|watch" "d|unwatch" "N|background check" "f|free port"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $BK == pending || $BK == none ]] && ((SHEET != 2)); then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_listen "$GI" ;;
	1) det_conn "$GI" ;;
	2) det_watch "$GI" ;;
	3) det_base "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("K|kill" "t|stop owner" "v|view" "i|watch" "f|free port" "M|traffic" "C|capture" "B|baseline" "p|loopback" "S|sudo" "A|auto") ;;
	1)
		KK=("v|view" "K|kill" "t|stop owner")
		sel_gi && deny_ok "${C_RA[$GI]}" && KK+=("x|deny")
		KK+=("w|per address" "M|traffic" "C|capture" "p|loopback" "A|auto")
		;;
	2) KK=("R|check all" "i|watch" "d|unwatch" "N|background" "f|free port") ;;
	3) KK=("B|save all" "N|background" "S|sudo") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} listening  ${R}${YE}●${R}${DI} exposed  ${R}${RE}●${R}${DI} dangerous${R}"
		ST_P="  ● listening  ● exposed  ● dangerous"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} established  ${R}${YE}●${R}${DI} close-wait / opening${R}"
		ST_P="  ● established  ● close-wait / opening"
		;;
	3)
		ST_C="  ${GR}●${R}${DI} as expected  ${R}${YE}●${R}${DI} changed  ${R}${RE}●${R}${DI} changed and exposed${R}"
		ST_P="  ● as expected  ● changed  ● changed and exposed"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} open / listening  ${R}${RE}●${R}${DI} closed  ${R}${DI}○ free / unchecked${R}"
		ST_P="  ● open / listening  ● closed  ○ free / unchecked"
		;;
	esac
	if ((HIDE_LO && SHEET <= 1)); then
		ST_C+="${DI}  ·  loopback hidden${R}"
		ST_P+="  ·  loopback hidden"
	fi
}

sheet_counts() {
	local x=0 i n=0
	case $SHEET in
	0)
		for i in ${P_ORD[@]+"${P_ORD[@]}"}; do
			l_state "$i"
			[[ $SC2 != g ]] && x=$((x + 1))
		done
		CNP="${COUNT} shown  ·  ${x} exposed"
		;;
	1)
		for i in ${C_ORD[@]+"${C_ORD[@]}"}; do n=$((n + C_N[i])); done
		CNP="${COUNT} shown  ·  ${n} connections"
		;;
	3)
		for i in ${DF_K[@]+"${DF_K[@]}"}; do [[ $i == same ]] || n=$((n + 1)); done
		CNP="${COUNT} shown  ·  ${n} changed"
		;;
	*)
		for ((i = 0; i < ${#W_TGT[@]}; i++)); do
			w_state "$i"
			[[ $SC2 == g ]] && n=$((n + 1))
		done
		CNP="${COUNT} watched  ·  ${n} up"
		;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local au=off
	((AUTO > 0)) && au="${AUTO}s"
	case $BK in
	pending)
		H2P="sockets …"
		H2="${DI}${H2P}${R}"
		;;
	none)
		H2P="no socket table"
		H2="${RE}${H2P}${R}"
		;;
	*)
		bk_label
		H2P="$BKL  ·  auto $au"
		((ADMIN)) && H2P+="  ·  all owners"
		H2="${DI}${H2P}${R}"
		if (($1 < 100)); then
			H2P="$BKL  ·  $au"
			H2="${DI}${H2P}${R}"
		fi
		;;
	esac
}

empty_msg() {
	case $BK in
	pending) EMSG="reading sockets…" ;;
	none) EMSG="no ss, netstat or lsof — r retries" ;;
	*)
		if [[ -n $QUERY ]]; then
			EMSG="nothing matches “${QUERY}” — Esc clears"
		elif ((SHEET == 2)); then
			EMSG="no watched ports — i adds one"
		elif ((SHEET == 3)); then
			EMSG="no baseline — B saves what listens now"
			[[ -n $BASE_LOST ]] && EMSG="not comparable: saved with other rights"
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
	wcmd) set -- "${@:2}" ;;
	dkr) set -- docker "${@:2}" ;;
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
		"${B}PgUp PgDn${R}      jump one page"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      actions · details · check now"
		"${B}/${R}              search (port, process, user, address)"
		"${B}r${R}              refresh"
		""
		"${A}owner${R}          ${B}K${R} kill (TERM, then KILL) ${DI}·${R} ${B}v${R} view process"
		"               ${B}t${R} stop it properly: unit, container, service"
		"${A}listening${R}      ${B}i${R} watch this port ${DI}·${R} ${B}f${R} find a free port"
		"               ${B}O${R} open its tool: docker (container) or firewall"
		"               ${B}p${R} hide loopback ${DI}·${R} ${B}S${R} rescan as root (all owners)"
		"${A}check${R}          ${B}Enter${R} check one ${DI}·${R} ${B}R${R} check all ${DI}·${R} ${B}d${R} unwatch"
		"               ${B}N${R} check in the background, tell a channel"
		"${A}connections${R}    ${B}w${R} count per remote address ${DI}·${R} ${B}x${R} deny it (firewall)"
		"${A}baseline${R}       ${B}B${R} save what listens now ${DI}·${R} ${B}Enter${R} accept a change"
		"${A}traffic${R}        ${B}M${R} bytes per second ${DI}·${R} ${B}C${R} capture packets to a file"
		"${A}live${R}           ${B}A${R} auto-refresh off / 2 / 5 / 10 s"
		"${A}safety${R}         system processes need their pid typed back"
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
need_bk() {
	case $BK in
	pending)
		toast "still reading sockets…" "$YE"
		return 1
		;;
	none)
		toast "no socket table — r retries" "$RE"
		return 1
		;;
	esac
	return 0
}

owner_of_sel() { # -> OP (pid) ON (name) OU (user) OPORT (listener port, "" on connections)
	OP="" ON="" OU="" OPORT="" OPROTO=""
	sel_gi && ((SHEET < 3)) || return 1
	case $SHEET in
	0) OP=${P_PID[$GI]} ON=${P_NAME[$GI]} OU=${P_USER[$GI]} OPORT=${P_PORT[$GI]} OPROTO=${P_PROTO[$GI]} ;;
	1) OP=${C_PID[$GI]} ON=${C_NAME[$GI]} OU=${C_USER[$GI]} ;;
	2)
		((W_LOC[GI])) && listener_of "${W_PORT[$GI]}" || return 1
		OP=${P_PID[$LI]} ON=${P_NAME[$LI]} OU=${P_USER[$LI]} OPORT=${P_PORT[$LI]} OPROTO=${P_PROTO[$LI]}
		;;
	esac
	local v="_PO_${OP:-x}" oi
	oi=${!v:-}
	[[ -n $oi && -z $OU ]] && OU=${O_USER[$oi]}
	return 0
}

pt_kill_argv() { # SIGNAL pid -> PKC (sudo for another user's process)
	pk_signal_argv "$1" "$2"
	if ! pt_on_win && [[ -n $OU && $OU != "$ME" && ${EUID:-1} != 0 ]]; then
		PKC=(as_root "${PKC[@]}")
	fi
}

pt_send() { # SIGNAL pid : pk_escalate's sender
	pt_kill_argv "$1" "$2"
	run_shown "${PKC[@]}"
}

pid_guard() { # pid name port (open terminal) -> 0 to go ahead
	local pid=$1 name=$2 port=$3 sp=""
	if pk_sys_pid "$pid" any; then
		printf '  %spid %s is the system itself — not killed.%s\n' "$RE" "$pid" "$R"
		return 1
	fi
	if [[ $pid == "$$" || $pid == "${PPID:-}" ]]; then
		printf '  %sthat is this toolbox — not killed.%s\n' "$RE" "$R"
		return 1
	fi
	[[ -n ${SSH_CONNECTION:-} ]] && sp=${SSH_CONNECTION##* }
	if [[ -n $sp && $port == "$sp" ]] || pk_critical "$name"; then
		if [[ -n $sp && $port == "$sp" ]]; then
			printf '  %sThis is the SSH server carrying your current session (port %s).%s\n' "$RE" "$sp" "$R"
		else
			printf '  %s%s is a system process; killing it can take the machine or your session down.%s\n' "$YE" "$name" "$R"
		fi
		pk_typed "$pid" "  Type the pid ($pid) to go ahead: "
		return
	fi
	confirm_yes "  Send TERM to $name (pid $pid)? [y/N] "
}

print_owner() { # (open terminal) what is about to be acted on
	local v oi i ports=""
	printf '  process  %s\n  pid      %s\n' "${ON:-?}" "$OP"
	v="_PO_${OP:-x}"
	oi=${!v:-}
	[[ -n $oi ]] && printf '  user     %s\n  command  %s\n' "${O_USER[$oi]}" "${O_CMD[$oi]}"
	for i in ${P_ORD[@]+"${P_ORD[@]}"}; do
		[[ ${P_PID[$i]} == "$OP" ]] && ports+=" ${P_PORT[$i]}/${P_PROTO[$i]}"
	done
	[[ -n $ports ]] && printf '  listens %s\n' "$ports"
	printf '\n'
}

do_kill() { # K
	need_bk || return
	action_busy && return
	one_owner || return
	owner_of_sel || {
		not_here K "select a listener or a connection"
		return
	}
	if [[ -z $OP ]]; then
		if pt_on_win; then toast "no owner pid for this socket" "$YE"; else toast "owner not visible — S rescans as root" "$YE"; fi
		return
	fi
	term_open "Kill — ${ON:-?} (pid $OP)"
	print_owner
	stop_hint
	kill_body
}

kill_body() { # (open terminal, owner_of_sel done) TERM, wait, offer KILL, close
	if [[ -z $OP ]]; then
		term_close "no owner pid for this socket" "$YE"
		return
	fi
	if ! pid_guard "$OP" "$ON" "$OPORT"; then
		printf '  cancelled — nothing was killed.\n'
		term_close "kill cancelled"
		return
	fi
	printf '\n'
	# The pid was read at the last scan: signal it only while it is still
	# that program (lib/procs.sh, pid reuse).
	pk_keep_same "$OP" "$ON"
	if [[ -n $PK_GONE ]]; then
		printf '  %spid %s is no longer %s — nothing was sent. Press r to scan again.%s\n' "$YE" "$OP" "${ON:-that process}" "$R"
		term_close "pid $OP is no longer ${ON:-that process}" "$YE"
		return
	fi
	pk_escalate pt_send "$OP"
	case $PK_RES in
	ended) term_close "✔ ${ON:-pid $OP} ($OP) ended" "$GR" ;;
	forced) term_close "✔ ${ON:-pid $OP} ($OP) killed" "$GR" ;;
	kept) term_close "${ON:-pid $OP} is still running" "$YE" ;;
	*) term_close "✖ ${ON:-pid $OP} ($OP) survived KILL" "$RE" ;;
	esac
}

owner_kind() { # -> OK_KIND (docker | unit | winsvc | brew) and OK_NAME; 1 when none
	local v oi k t
	OK_KIND="" OK_NAME=""
	if [[ -n $OPORT ]]; then
		v="_PK_${OPROTO:-tcp}_$OPORT"
		if [[ -n ${!v:-} ]]; then
			k=${!v}
			OK_KIND=docker OK_NAME=${K_NAME[$k]}
			return 0
		fi
	fi
	v="_PO_${OP:-x}"
	oi=${!v:-}
	if [[ -n $oi && -n ${O_UNIT[$oi]} ]]; then
		OK_KIND=unit OK_NAME=${O_UNIT[$oi]}
		return 0
	fi
	if [[ -n $oi && ${O_CMD[$oi]} == */Cellar/* ]]; then
		t=${O_CMD[$oi]#*/Cellar/}
		OK_KIND=brew OK_NAME=${t%%/*}
		return 0
	fi
	if [[ -n $OP ]]; then
		for k in ${P_ORD[@]+"${P_ORD[@]}"}; do
			if [[ ${P_PID[$k]} == "$OP" && -n ${P_SVC[$k]} ]]; then
				OK_KIND=winsvc OK_NAME=${P_SVC[$k]}
				return 0
			fi
		done
	fi
	return 1
}

stop_hint() { # (open terminal) a better way than kill, when there is one
	owner_kind || return 0
	case $OK_KIND in
	docker) printf '  %sThe port is published by container %s — t stops it cleanly (a killed proxy comes back).%s\n\n' "$YE" "$OK_NAME" "$R" ;;
	unit) printf '  %sRuns as systemd unit %s — t stops it (a killed unit may be restarted).%s\n\n' "$YE" "$OK_NAME" "$R" ;;
	brew) printf '  %sA Homebrew service (%s) — t runs brew services stop.%s\n\n' "$YE" "$OK_NAME" "$R" ;;
	winsvc) printf '  %sHosts the Windows service(s): %s — t stops a service cleanly.%s\n\n' "$YE" "$OK_NAME" "$R" ;;
	esac
}

stop_check() { # (owner_of_sel done) -> 0 when t can act, else MSG (why not)
	MSG=""
	if ! owner_kind; then
		MSG="no unit, container or service owns ${ON:-it} — K kills the process"
		return 1
	fi
	case $OK_KIND in
	docker)
		command -v docker >/dev/null 2>&1 || MSG="docker is not on PATH"
		;;
	unit)
		[[ -n ${SSH_CONNECTION:-} && $OK_NAME == ssh*.service ]] &&
			MSG="$OK_NAME carries your SSH session — use the services tool"
		;;
	brew)
		command -v brew >/dev/null 2>&1 || MSG="brew is not on PATH"
		;;
	winsvc)
		((ADMIN)) || MSG="stopping a Windows service needs Git Bash run as administrator"
		;;
	esac
	[[ -z $MSG ]]
}

do_stop() { # t : stop the owner through its service manager
	need_bk || return
	action_busy && return
	one_owner || return
	owner_of_sel || {
		not_here t "select a listener or a connection"
		return
	}
	if ! stop_check; then
		toast "$MSG" "$YE"
		return
	fi
	term_open "Stop — ${OK_NAME}"
	print_owner
	stop_body
}

stop_body() { # (open terminal, stop_check passed) confirm, stop, close
	local -a cmd=() svcs=()
	local a n w svc
	case $OK_KIND in
	docker) cmd=(dkr stop "$OK_NAME") ;;
	unit) cmd=(as_root systemctl stop "$OK_NAME") ;;
	brew) cmd=(brew services stop "$OK_NAME") ;;
	winsvc)
		read -ra svcs <<<"$OK_NAME"
		if ((${#svcs[@]} > 1)); then
			printf '  pid %s hosts %s services:\n' "$OP" "${#svcs[@]}"
			n=1
			for w in "${svcs[@]}"; do
				printf '    %s) %s\n' "$n" "$w"
				n=$((n + 1))
			done
			ask a "  Stop which one (number, empty cancels)? "
			if ! [[ $a =~ ^[0-9]+$ ]] || ((a < 1 || a > ${#svcs[@]})); then
				term_close "stop cancelled"
				return
			fi
			svc=${svcs[$((a - 1))]}
		else
			svc=${svcs[0]}
		fi
		cmd=(wcmd sc.exe stop "$svc")
		OK_NAME=$svc
		;;
	esac
	if ! confirm_yes "  Stop $OK_KIND $OK_NAME? [y/N] "; then
		printf '  cancelled — nothing was stopped.\n'
		term_close "stop cancelled"
		return
	fi
	printf '\n'
	if run_shown "${cmd[@]}"; then
		term_close "✔ $OK_NAME stopped" "$GR"
	else
		term_close "✖ could not stop $OK_NAME" "$RE"
	fi
}

view_proc() { # pid : everything about one process (paged)
	local pid=$1 o
	printf 'PROCESS %s\n\n' "$pid"
	if pt_on_win; then
		wcmd tasklist.exe /V /FO LIST /FI "PID eq $pid" 2>/dev/null | tr -d '\r'
		if command -v powershell.exe >/dev/null 2>&1; then
			o=$(wcmd powershell.exe -NoProfile -NonInteractive -Command "(Get-CimInstance Win32_Process -Filter 'ProcessId=$pid').CommandLine" 2>/dev/null | tr -d '\r')
			[[ -n $o ]] && printf '\nCommand line:\n  %s\n' "$o"
		fi
		printf '\nSockets (netstat -ano):\n'
		wcmd netstat.exe -ano 2>/dev/null | tr -d '\r' | while read -r a b c d e; do
			[[ $e == "$pid" || ($a == UDP && $d == "$pid") ]] && printf '  %s %s %s %s\n' "$a" "$b" "$c" "$d"
		done
	else
		ps -o pid,ppid,user,etime,args -p "$pid" 2>/dev/null || ps -o pid,ppid,user,etime,args 2>/dev/null | while read -r a b; do [[ $a == PID || $a == "$pid" ]] && printf '%s %s\n' "$a" "$b"; done
		if [[ -r /proc/$pid/status ]]; then
			printf '\n'
			while IFS= read -r o; do
				case $o in Name:* | State:* | PPid:* | Threads:* | VmRSS:* | VmSize:* | Uid:*) printf '  %s\n' "$o" ;; esac
			done <"/proc/$pid/status"
			[[ -r /proc/$pid/cwd ]] && printf '  cwd:\t%s\n' "$(readlink "/proc/$pid/cwd" 2>/dev/null)"
		fi
		if command -v lsof >/dev/null 2>&1; then
			printf '\nOpen network files (lsof -nP -a -i -p %s):\n' "$pid"
			lsof -nP -a -i -p "$pid" 2>/dev/null
			o=$(lsof -nP -p "$pid" 2>/dev/null | wc -l)
			printf '\n%s open files in total\n' "${o// /}"
		fi
	fi
}

rdns() { # ip -> a name, or nothing
	local o
	if command -v getent >/dev/null 2>&1 && ! pt_on_win; then
		o=$(getent hosts "$1" 2>/dev/null)
		printf '%s' "${o##* }"
	elif command -v nslookup >/dev/null 2>&1 || command -v nslookup.exe >/dev/null 2>&1; then
		o=$(wcmd nslookup "$1" 2>/dev/null | tr -d '\r')
		o=${o#*[Nn]ame}
		[[ $o == *=* ]] && o=${o#*= } || o=${o#*:}
		o=${o#"${o%%[![:space:]]*}"}
		printf '%s' "${o%%[[:space:]]*}"
	fi
}

do_view() { # v
	need_bk || return
	action_busy && return
	one_owner || return
	if ! owner_of_sel || [[ -z $OP ]]; then
		toast "no process to view here" "$YE"
		return
	fi
	if ((SHEET == 1)); then
		local i=$GI n
		term_open "Connections — ${ON:-?} → ${C_RA[$i]}"
		printf '  looking up %s…\n' "${C_RA[$i]}"
		n=$(rdns "${C_RA[$i]}")
		printf '  remote   %s%s\n  ports    %s\n  local    %s\n  count    %s (%s established, %s close-wait)\n\n' \
			"${C_RA[$i]}" "${n:+  ($n)}" "${C_RPS[$i]# }" "${C_LPS[$i]# }" "${C_N[$i]}" "${C_EST[$i]}" "${C_CW[$i]}"
		view_proc "$OP" | sed 's/^/  /'
		term_close
		return
	fi
	term_open "View — ${ON:-?} (pid $OP)"
	page view_proc "$OP"
	term_close
}

save_watch_add() { # target label
	local d=${WATCH_FILE%/*}
	gate "add $1 to $WATCH_FILE" || return 1
	[[ -d $d ]] || mkdir -p "$d" 2>/dev/null
	if [[ ! -e $WATCH_FILE ]]; then
		printf '# Watched ports for the ports tool: target|label  (target = port or host:port)\n' >"$WATCH_FILE" || return 1
	fi
	printf '%s|%s\n' "$1" "${2//|/!}" >>"$WATCH_FILE"
}

do_watch() { # i : add a watched port / host:port
	action_busy && return
	term_open "Watch a port"
	watch_body
}

watch_body() { # (open terminal) ask, validate, save, close
	local def="" lbl="" t l i ra
	case $SHEET in
	0)
		if sel_gi; then
			def=${P_PORT[$GI]}
			short_name "${P_NAME[$GI]}"
			lbl=$SN
			[[ $lbl == "?" ]] && lbl=""
		fi
		;;
	1)
		if sel_gi; then
			ra=${C_RA[$GI]}
			[[ $ra == *:* ]] && ra="[$ra]"
			def="$ra:${C_RPS[$GI]%% *}"
		fi
		;;
	esac
	printf '  %sA port on this machine (5432) or host:port elsewhere (db.example.com:5432).%s\n' "$DI" "$R"
	printf '  %sSaved in %s. Empty cancels.%s\n\n' "$DI" "$WATCH_FILE" "$R"
	ask t "  target  " "$def"
	t=${t// /}
	if [[ -z $t ]]; then
		term_close "watch cancelled"
		return
	fi
	if ! parse_target "$t"; then
		printf '\n  %s"%s" is not a port or host:port.%s\n' "$YE" "$t" "$R"
		term_close "not a port: $t" "$YE"
		return
	fi
	[[ -z $TH ]] && t=$TP
	for ((i = 0; i < ${#W_TGT[@]}; i++)); do
		if [[ ${W_TGT[$i]} == "$t" ]]; then
			term_close "$t is already watched" "$YE"
			return
		fi
	done
	if [[ -z $lbl ]]; then
		pt_wellknown "$TP"
		lbl=$PT_WK
	fi
	ask l "  label   " "$lbl"
	if ! save_watch_add "$t" "$l"; then
		term_close "could not write $WATCH_FILE" "$RE"
		return
	fi
	load_watch
	SHEET_JUMP=2
	term_close "watching $t — Enter on the CHECK sheet checks it" "$GR"
}

do_unwatch() { # d on CHECK
	((SHEET == 2)) || {
		not_here d "unwatch works on the CHECK sheet"
		return
	}
	action_busy && return
	sel_gi || return
	local t=${W_TGT[$GI]} line tmp n=0 tg
	gate "remove $t from $WATCH_FILE" || return
	tmp="$WATCH_FILE.tmp.$$"
	: >"$tmp" || {
		toast "could not write $WATCH_FILE" "$RE"
		return
	}
	while IFS= read -r line || [[ -n $line ]]; do
		tg=${line%$'\r'}
		tg=${tg%%|*}
		tg=${tg// /}
		if [[ $tg == "$t" ]] && ((n == 0)); then
			n=1
			continue
		fi
		printf '%s\n' "${line%$'\r'}" >>"$tmp"
	done <"$WATCH_FILE"
	mv -f -- "$tmp" "$WATCH_FILE"
	load_watch
	build_list
	toast "stopped watching $t" "$GR"
}

do_check() { # Enter on CHECK : one target
	sel_gi || {
		do_watch
		return
	}
	action_busy && return
	[[ $JOB == probe ]] && return
	PROBE_FOCUS=${W_TGT[$GI]}
	start_probe "${W_TGT[$GI]}"
}

do_check_all() { # R
	((SHEET == 2)) || {
		not_here R "check all works on the CHECK sheet"
		return
	}
	action_busy && return
	((${#W_TGT[@]})) || {
		toast "nothing watched — i adds a port" "$YE"
		return
	}
	PROBE_FOCUS=""
	start_probe "${W_TGT[@]}"
}

port_taken() { # port -> 0 when something listens on it
	local v="_PP_tcp_$1"
	[[ -n ${!v:-} ]] && return 0
	# ss, netstat and Windows netstat list every listener even without root;
	# lsof does not, so there a local connect double-checks.
	[[ $BK == lsof && $ADMIN == 0 ]] && pt_tcp_probe 127.0.0.1 "$1" 1 && return 0
	return 1
}

do_free() { # f : find free ports from a start number
	action_busy && return
	local start=8000 p n=0 found="" a
	if [[ $SHEET == 0 ]] && sel_gi; then start=$((P_PORT[GI] + 1)); fi
	((SHEET == 2)) && sel_gi && start=$((W_PORT[GI] + 1))
	term_open "Find a free port"
	ask a "  start at " "$start"
	[[ $a =~ ^[0-9]+$ ]] && ((10#$a >= 1 && 10#$a <= 65535)) || {
		printf '\n  %s"%s" is not a port.%s\n' "$YE" "$a" "$R"
		term_close "not a port: $a" "$YE"
		return
	}
	p=$((10#$a))
	printf '\n  checking from %s (the socket table, then a local connect)…\n' "$p"
	while ((p <= 65535 && n < 5)); do
		if ! port_taken "$p"; then
			found+=" $p"
			n=$((n + 1))
		fi
		p=$((p + 1))
	done
	if ((n == 0)); then
		term_close "no free port from $a" "$YE"
		return
	fi
	printf '\n  %sfree now:%s%s\n' "$GR" "$found" "$R"
	printf '  %s(free at this moment — another program can still take it before you do)%s\n\n' "$DI" "$R"
	local first=${found# }
	first=${first%% *}
	if confirm_yes "  Watch $first? [y/N] "; then
		save_watch_add "$first" "" && load_watch
	fi
	term_close "free:$found" "$GR"
}

do_sudo() { # S : rescan through sudo (every owner visible)
	need_bk || return
	action_busy && return
	if pt_on_win; then
		toast "not needed on Windows: netstat -ano shows every owner" "$DI"
		return
	fi
	if [[ ${EUID:-1} == 0 ]]; then
		toast "already root — every owner is visible" "$DI"
		return
	fi
	if ((SUDO_SCAN)); then
		SUDO_SCAN=0
		start_scan "back to your own view (no sudo)"
		return
	fi
	command -v sudo >/dev/null 2>&1 || {
		toast "sudo is not installed" "$RE"
		return
	}
	term_open "Rescan as root"
	printf '  %sThe scan runs through sudo -n so other users'"'"' sockets show their owners.%s\n\n' "$DI" "$R"
	if run_read sudo -v; then
		SUDO_SCAN=1
		term_close "rescanning as root — S again goes back" "$GR"
	else
		term_close "sudo failed — still your own view" "$RE"
	fi
}

do_loopback() { # p
	((SHEET <= 1)) || {
		not_here p "hide loopback works on listening and connections"
		return
	}
	HIDE_LO=$((! HIDE_LO))
	build_list
	if ((HIDE_LO)); then toast "loopback-only rows hidden — p shows them" "$DI"; else toast "loopback rows shown" "$DI"; fi
}

do_auto() { # A : off / 2 / 5 / 10 s
	case $AUTO in 0) AUTO=2 ;; 2) AUTO=5 ;; 5) AUTO=10 ;; *) AUTO=0 ;; esac
	IDLE_EVERY=$((AUTO > 0 ? 1 : 0))
	if ((AUTO)); then toast "auto-refresh every ${AUTO}s (listening, connections)" "$GR"; else toast "auto-refresh off — r refreshes" "$DI"; fi
}

do_menu() { # Enter on a listener : what it is, then one action
	need_bk || return
	sel_gi || return
	action_busy && return
	local a
	owner_of_sel
	pt_wellknown "$OPORT"
	term_open "Port $OPORT/$OPROTO${PT_WK:+ · $PT_WK}"
	print_owner
	stop_hint
	printf '  %sK%s kill   %st%s stop the owner properly   %sv%s view the process   %si%s watch   %sEnter%s back\n\n' \
		"$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R"
	ask a "  choice: "
	case $a in
	K | k) kill_body ;;
	t)
		if stop_check; then
			stop_body
		else
			printf '\n  %s%s%s\n' "$YE" "$MSG" "$R"
			term_close "$MSG" "$YE"
		fi
		;;
	v)
		if [[ -n $OP ]]; then page view_proc "$OP"; fi
		term_close
		;;
	i)
		printf '\n'
		watch_body
		;;
	*) term_close ;;
	esac
}

activate() { # Enter / o / second click
	if [[ $BK == none ]] && ((SHEET != 2)); then
		start_scan
		return
	fi
	case $SHEET in
	0)
		if sel_gi; then do_menu; else start_scan "refreshed"; fi
		;;
	1)
		if sel_gi; then do_view; else start_scan "refreshed"; fi
		;;
	2) do_check ;;
	3) do_accept ;;
	esac
}

SHEET_JUMP=""
handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) && case "$EV" in
	KEY:K) do_kill ;;
	KEY:t) do_stop ;;
	KEY:v) do_view ;;
	KEY:i) do_watch ;;
	KEY:d) do_unwatch ;;
	KEY:f) do_free ;;
	KEY:R) do_check_all ;;
	KEY:S) do_sudo ;;
	KEY:p) do_loopback ;;
	KEY:A) do_auto ;;
	KEY:M) do_traffic ;;
	KEY:w) do_remotes ;;
	KEY:x) do_deny ;;
	KEY:C) do_capture ;;
	KEY:B) do_baseline ;;
	KEY:N) do_sched ;;
	KEY:O) sheet_jump "opens docker or firewall for a listening port (sheet 01)" ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	if [[ -n $SHEET_JUMP ]]; then
		set_sheet "$SHEET_JUMP"
		SHEET_JUMP=""
	fi
	return 0
}

# --- Non-interactive tables (need lib/ports.sh, not lib/tui.sh) ------------------
cli_verb() { # one of tool.conf's verbs= (act_cli, lib/tui.sh)
	local v=$1 port=${2:-} proto=tcp
	shift
	if [[ -z ${_PT_LIB_LOADED:-} ]]; then
		cli_bad "needs lib/ports.sh from the toolbox"
		return
	fi
	load_watch
	load_state
	case $v in
	baseline)
		base_load
		scan_apply <<<"$(scan_job quick)"
		do_baseline
		;;
	capture)
		[[ $port == */* ]] && proto=${port##*/} port=${port%%/*}
		if ! [[ $port =~ ^[1-9][0-9]{0,4}$ && $proto =~ ^(tcp|udp)$ ]] || ((port > 65535)); then
			cli_bad "\"$1\" is not a port (443 or 53/udp)"
			return
		fi
		capture_go any "$2" "$3" 1000000 102400 "$proto" port "$port"
		case $? in
		0) [[ -n $GATE ]] || { rate_h "$NT_CAP_BYTES" && toast "$RH in $CAP_FILE" "$GR"; } ;;
		2) cli_bad "$MSG" ;;
		*) ((CLI_RAN)) && toast "$MSG" "$YE" ;;
		esac
		;;
	schedule)
		if ! sched_ok; then
			cli_bad "$MSG"
		elif [[ " $SCHED_MIN " != *" $1 "* ]]; then
			cli_bad "minutes: one of $SCHED_MIN"
		elif [[ -n ${2:-} ]] && ! { ports_channels && nt_find "$2"; }; then
			cli_bad "${NT_ERR:-no channel named $2 (./cli.sh notify list)}"
		else
			sc_where "$SC_TAG"
			say "Every $1 min from $SC_WHERE${2:+, telling $2}."
			confirm_yes "  Install it? [y/N] " && sched_put "$1" "${2:-}"
		fi
		;;
	unschedule)
		if ! sched_ok; then
			cli_bad "$MSG"
			return
		fi
		sc_state "$SC_TAG"
		if [[ $SC_ST != on ]]; then
			cli_same "no background check is scheduled"
		else
			confirm_yes "  Remove the background check? [y/N] " && sched_put 0 ""
		fi
		;;
	esac
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n t ch out="" opened=0
	local -a want=()
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'ports: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin ports "$@" || return "$CK_RC"
	if [[ -z ${_PT_LIB_LOADED:-} ]]; then
		ck_add unknown - "needs lib/ports.sh from the toolbox"
		ck_end
		return
	fi
	ch=$CK_CH CK_CH="" # told here, and only when something changes
	load_watch
	load_state
	base_load
	for n in ${W_TGT[@]+"${W_TGT[@]}"}; do ck_want "$n" && want+=("$n"); done
	if ((${#want[@]})); then
		out=$(probe_job "${want[@]}")
		state_open
		probe_apply <<<"$out"
		opened=1
	fi
	for ((i = 0; i < ${#W_TGT[@]}; i++)); do
		n=${W_TGT[$i]}
		ck_want "$n" || continue
		if [[ $out != *"Q|$n|"* ]] || ! res_of "$n"; then
			ck_add unknown "$n" "not checked"
			continue
		fi
		t=${W_LBL[$i]:+${W_LBL[$i]}: }${R_RES[$RI]}
		TK_KEY+=("$n") TK_TXT+=("$n $t")
		if [[ ${R_RES[$RI]} == open ]]; then
			ck_add ok "$n" open
			TK_ST+=(up)
		else
			ck_add crit "$n" "$t"
			TK_ST+=(down)
		fi
	done
	# The baseline counts only once one was saved.
	t=0
	((BASE_ON && ! ${#CK_ONLY[@]})) && t=1
	for n in ${CK_ONLY[@]+"${CK_ONLY[@]}"}; do ((BASE_ON)) && [[ $n == tcp/* || $n == udp/* ]] && t=1; done
	if ((t)); then
		pt_detect
		scan_apply <<<"$(scan_job quick)"
		if [[ $BK == none || $BK == pending ]]; then
			ck_add unknown - "${BK_NOTE:-could not read the socket table}"
		elif [[ -n $BASE_LOST ]]; then
			ck_add unknown - "$BASE_LOST"
		else
			for ((i = 0; i < ${#DF_K[@]}; i++)); do
				df_row "$i"
				n="$DF_PR/$DF_PO"
				ck_want "$n" || continue
				ck_add "$DF_LV" "$n" "$DF_TXT"
				TK_KEY+=("$n") TK_TXT+=("$n $DF_TXT")
				if [[ $DF_LV == ok ]]; then TK_ST+=(up); else TK_ST+=(down); fi
			done
			# A new port that is gone again is in no row: that is good news too.
			((${#CK_ONLY[@]})) || for ((i = 0; i < ${#TL_KEY[@]}; i++)); do
				n=${TL_KEY[$i]}
				[[ ${TL_CH[$i]} == "$ch" && $n == ???/* && " ${TK_KEY[*]:-} " != *" $n "* ]] || continue
				TK_KEY+=("$n") TK_ST+=(up) TK_TXT+=("$n as in the baseline")
			done
		fi
	fi
	if [[ -n $ch ]] && ((${#TK_KEY[@]})); then
		((opened)) || state_open
		opened=1
		tell "$ch"
	fi
	((opened)) && { save_state || printf 'ports: cannot write %s: no history, and a change may be told twice\n' "$STATE_FILE" >&2; }
	ck_end
}

print_json() { # --list --json : listeners, connections, watched ports; nothing is probed
	local i v oi unit ct ex
	if [[ -z ${_PT_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'ports: --json needs lib/ports.sh and lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	base_load
	scan_apply <<EOF
$(scan_job full)
EOF
	load_watch
	load_state
	js_open ports
	v=""
	((BASE_ON)) && v=$BASE_AT
	js_val backend "$BK" note "$BK_NOTE" baseline_saved# "$v" baseline_note "$BASE_LOST"
	js_table listening
	for i in ${P_ORD[@]+"${P_ORD[@]}"}; do
		l_state "$i"
		ex=0
		[[ $SS == exposed ]] && ex=1
		pt_wellknown "${P_PORT[$i]}"
		v="_PK_${P_PROTO[$i]}_${P_PORT[$i]}"
		ct=""
		[[ -n ${!v:-} ]] && ct=${K_NAME[${!v}]}
		v="_PO_${P_PID[$i]:-x}"
		oi=${!v:-}
		unit=""
		[[ -n $oi ]] && unit=${O_UNIT[$oi]}
		js_row proto "${P_PROTO[$i]}" port# "${P_PORT[$i]}" addresses "${P_ADDRS[$i]}" ip "${P_FAM[$i]}" \
			pid# "${P_PID[$i]:-}" process "${P_NAME[$i]:-}" user "${P_USER[$i]:-}" scope "${P_SC[$i]}" \
			exposed? "$ex" well_known "$PT_WK" container "$ct" unit "$unit" windows_service "${P_SVC[$i]:-}" baseline "${P_DF[$i]:-}"
	done
	js_table connections
	for i in ${C_ORD[@]+"${C_ORD[@]}"}; do
		js_row process "${C_NAME[$i]:-}" pid# "${C_PID[$i]:-}" remote "${C_RA[$i]}" remote_ports "${C_RPS[$i]# }" \
			count# "${C_N[$i]}" established# "${C_EST[$i]}" close_wait# "${C_CW[$i]}"
	done
	js_table watched
	for ((i = 0; i < ${#W_TGT[@]}; i++)); do
		if res_of "${W_TGT[$i]}"; then
			js_row target "${W_TGT[$i]}" label "${W_LBL[$i]:-}" local? "${W_LOC[$i]}" last "${R_RES[$RI]}" \
				last_at# "${R_AT[$RI]}" since# "${R_SINCE[$RI]}"
		else js_row target "${W_TGT[$i]}" label "${W_LBL[$i]:-}" local? "${W_LOC[$i]}"; fi
	done
	js_table baseline
	for ((i = 0; i < ${#DF_K[@]}; i++)); do
		df_row "$i"
		js_row proto "$DF_PR" port# "$DF_PO" process "$DF_NM" change "${DF_K[$i]}" level "$DF_LV" text "$DF_TXT"
	done
	js_close
	[[ $BK != none ]]
}

print_plain() {
	local i n x=0 v oi sc wk st t t2
	if [[ -z ${_PT_LIB_LOADED:-} ]]; then
		printf 'ports: needs lib/ports.sh from the toolbox (not found at %s).\n' "$PT_LIB" >&2
		printf 'ports: run it from the toolbox folder (./cli.sh ports --list).\n' >&2
		return 1
	fi
	base_load
	scan_apply <<EOF
$(scan_job full)
EOF
	load_watch
	[[ -n ${_UT_LIB_LOADED:-} ]] && load_state
	printf '\n  %s %s\n' "PORTS MANAGER" "$TOOLBOX_VERSION"
	if [[ $BK == none ]]; then
		printf '  %s\n\n' "$BK_NOTE"
		return 1
	fi
	for i in ${P_ORD[@]+"${P_ORD[@]}"}; do
		l_state "$i"
		[[ $SC2 != g ]] && x=$((x + 1))
	done
	n=0
	for i in ${C_ORD[@]+"${C_ORD[@]}"}; do n=$((n + C_N[i])); done
	bk_label
	printf '  %s · %s listening · %s exposed · %s connections%s\n' "$BKL" "${#P_ORD[@]}" "$x" "$n" "${BK_NOTE:+ · $BK_NOTE}"
	printf '\n  LISTENING\n'
	printf '  %-5s %-6s %-24s %-8s %-22s %-11s %s\n' PROTO PORT ADDRESS PID PROCESS SCOPE SERVICE
	for i in ${P_ORD[@]+"${P_ORD[@]}"}; do
		l_state "$i"
		pt_wellknown "${P_PORT[$i]}"
		wk=$PT_WK
		v="_PK_${P_PROTO[$i]}_${P_PORT[$i]}"
		[[ -n ${!v:-} ]] && wk="docker:${K_NAME[${!v}]}"
		v="_PO_${P_PID[$i]:-x}"
		oi=${!v:-}
		[[ -n $oi && -n ${O_UNIT[$oi]} ]] && wk=${O_UNIT[$oi]}
		[[ -n ${P_SVC[$i]} ]] && wk=${P_SVC[$i]}
		t=${P_ADDRS[$i]}
		((${#t} > 24)) && t="${t:0:23}~"
		n=${P_NAME[$i]:-?}
		((${#n} > 22)) && n="${n:0:21}~"
		t2=${P_PROTO[$i]}
		[[ ${P_FAM[$i]} == 6 ]] && t2+=6
		printf '  %-5s %-6s %-24s %-8s %-22s %-11s %s\n' "$t2" "${P_PORT[$i]}" "$t" "${P_PID[$i]:--}" "$n" "$SS" "${wk:--}"
	done
	if ((${#C_ORD[@]})); then
		printf '\n  CONNECTIONS (by process)\n'
		printf '  %-22s %-8s %-40s %-6s %s\n' PROCESS PID REMOTE COUNT STATE
		for i in "${C_ORD[@]}"; do
			c_state "$i"
			t="${C_RA[$i]} :${C_RPS[$i]# }"
			((${#t} > 40)) && t="${t:0:39}~"
			n=${C_NAME[$i]:-?}
			((${#n} > 22)) && n="${n:0:21}~"
			printf '  %-22s %-8s %-40s %-6s %s\n' "$n" "${C_PID[$i]:--}" "$t" "${C_N[$i]}" "$SS"
		done
	fi
	if ((BASE_ON)); then
		x=0
		for n in ${DF_K[@]+"${DF_K[@]}"}; do [[ $n == same ]] || x=$((x + 1)); done
		printf '\n  BASELINE · %s\n' "${BASE_LOST:-$x changed}"
		for ((i = 0; i < ${#DF_K[@]}; i++)); do
			[[ ${DF_K[$i]} == same ]] && continue
			df_row "$i"
			printf '  %-5s %-6s %s\n' "$DF_PR" "$DF_PO" "$DF_TXT"
		done
	fi
	if ((${#W_TGT[@]})); then
		local -a rem=()
		for ((i = 0; i < ${#W_TGT[@]}; i++)); do ((W_LOC[i])) || rem+=("${W_TGT[$i]}"); done
		((${#rem[@]})) && probe_apply <<EOF
$(probe_job "${rem[@]}")
EOF
		printf '\n  WATCHED\n'
		printf '  %-30s %-20s %s\n' TARGET LABEL STATE
		for ((i = 0; i < ${#W_TGT[@]}; i++)); do
			w_state "$i"
			st=$SS
			res_of "${W_TGT[$i]}" && [[ -n ${R_MS[$RI]} ]] && st+=" (${R_MS[$RI]} ms)"
			printf '  %-30s %-20s %s\n' "${W_TGT[$i]}" "${W_LBL[$i]:--}" "$st"
		done
	fi
	if ! pt_on_win && ((! ADMIN)); then
		printf '\n  %s\n' "Other users' sockets show no owner: run as root (or S in the TUI) to see them."
	fi
	printf '\n  %s\n\n' "Run ./cli.sh ports in a terminal for the interactive UI."
	return 0
}

usage() { # the header from line 5 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		[[ $l == '# ===='* ]] && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	if declare -F cli_help >/dev/null; then cli_help; fi
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_PT_LIB_LOADED:-} || -z ${_PK_LIB_LOADED:-} ]]; then
		printf 'ports: missing shared library: %s\n' "$TUI_LIB / $PT_LIB / $PK_LIB" >&2
		printf 'ports: the TUI needs the toolbox root (lib/ two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="PORTS MANAGER"
	TUI_DWG="PRT-007"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	[[ -n $ME ]] || ME=$(id -un 2>/dev/null)
	load_watch
	load_state
	base_load
	# lib/net.sh: your own SSH session, which x never offers to deny.
	[[ -n ${_NT_LIB_LOADED:-} ]] && nt_ssh_session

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
		if [[ $1 != -* && -n ${_TUI_LIB_LOADED:-} ]]; then
			act_cli ports "$@"
			exit $?
		fi
		printf 'ports: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
