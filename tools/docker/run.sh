#!/usr/bin/env bash
# ============================================================================
#  DOCKER MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Containers, images, volumes, networks and compose projects from one screen.
#  Sheets 01 containers  02 images  03 volumes  04 networks
#         05 compose     06 system (disk usage, prune)
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  main action: shell/start · run · inspect · up/logs · prune
#         t start/stop  R restart  p pause/resume  K kill  d remove / down
#         e shell  L logs  x clear logs  v inspect  H history  S stats  X context
#         i new: run a container · pull an image · create volume/network
#         c prune (min. age)  Space mark  a all  r refresh  / find  ? help  s set
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll
#         click a sheet tab = switch
#  Flags  -l / --list   plain tables of every sheet (also used without a TTY)
#         -h / --help   this text
#  Needs  the docker CLI and a running engine; compose v2 (or docker-compose)
#         for compose actions. Destructive actions always ask first.
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Docker Manager needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"

# Shared TUI runtime, resolved from this script (never $PWD). A lone copy of
# this folder still prints its tables with --list; only the TUI needs it.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# --- Docker access ----------------------------------------------------------
# Git Bash rewrites arguments that look like POSIX paths (/bin/sh becomes
# C:/Program Files/Git/usr/bin/sh) before docker.exe sees them. Container
# paths and commands must reach the engine untouched; elsewhere the two
# variables mean nothing.
dk() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' docker "$@"; }

# Compose: the v2 plugin (`docker compose`), or the standalone docker-compose.
COMPOSE_CMD=""
COMPOSE_VER=""
dkc() {
	if [[ $COMPOSE_CMD == docker-compose ]]; then
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' docker-compose "$@"
	else
		dk compose "$@"
	fi
}

# `docker exec -it` / `run -it` need a real console. mintty (the default Git
# Bash window) is not one to docker.exe, and winpty bridges it.
needs_winpty() {
	[[ -n ${_TUI_LIB_LOADED:-} ]] && on_windows && [[ ${TERM_PROGRAM:-} == mintty ]] &&
		command -v winpty >/dev/null 2>&1
}
dk_tty() {
	if needs_winpty; then
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' winpty docker "$@"
	else
		dk "$@"
	fi
}

# Go templates for every listing. Fields are `|`-separated, and the one that
# may contain anything (the command) always comes last, so `read` keeps it
# whole. `|` cannot occur in names, states, ports, labels or sizes.
F_C='{{.ID}}|{{.Names}}|{{.State}}|{{.Image}}|{{.Status}}|{{.Ports}}|{{.Label "com.docker.compose.project"}}|{{.Label "com.docker.compose.project.working_dir"}}|{{.Label "com.docker.compose.project.config_files"}}|{{.Label "com.docker.compose.service"}}|{{.RunningFor}}|{{.Networks}}|{{.Mounts}}|{{.Command}}'
F_I='{{.ID}}|{{.Repository}}|{{.Tag}}|{{.Size}}|{{.CreatedSince}}'
F_V='{{.Name}}|{{.Driver}}|{{.Mountpoint}}|{{.Label "com.docker.compose.project"}}'
F_N='{{.ID}}|{{.Name}}|{{.Driver}}|{{.Scope}}|{{.Internal}}'
F_D='{{.Type}}|{{.TotalCount}}|{{.Active}}|{{.Size}}|{{.Reclaimable}}'
F_S='{{.ID}}|{{.CPUPerc}}|{{.MemUsage}}|{{.MemPerc}}|{{.NetIO}}|{{.BlockIO}}|{{.PIDs}}'

# --- State ------------------------------------------------------------------
SHEETS=6 # 0 containers  1 images  2 volumes  3 networks  4 compose  5 system
SHEET=0
SEL_MEM=(0 0 0 0 0 0) # each sheet keeps its own selection
SEL=0
OFF=0
QUERY=""
SEARCHING=0
HELP=0
SETTINGS=0
SET_ROW=0
TOAST=""
TOASTC=""
TOAST_ACK="" # compact layout: a toast differing from this is new and takes the key row
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="open"

ENGINE=pending # pending | ok | down | missing
ENGINE_ERR=""
ENGINE_VER="…"
ENGINE_OS=""
CTX=""
LOADED=0        # 1 once the first scan has been applied
EXTRA_PENDING=0 # 1 while disk usage and stats are being measured
JOB=""          # the running background job: scan | extra | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
NRUN=0
CNT=(0 0 0 0 0 0)

C_ID=() C_FULL=() C_NAME=() C_STATE=() C_IMAGE=() C_STATUS=() C_PORTS=()
C_PROJ=() C_WDIR=() C_CFG=() C_SVC=() C_AGE=() C_NETS=() C_MNT=() C_CMD=()
C_CPU=() C_MEM=() C_MEMP=() C_NETIO=() C_BLK=() C_PIDS=()
I_ID=() I_REPO=() I_TAG=() I_SIZE=() I_AGE=() I_USED=() I_USERS=()
V_NAME=() V_DRV=() V_MP=() V_PROJ=() V_USED=() V_USERS=()
N_ID=() N_NAME=() N_DRV=() N_SCOPE=() N_INT=() N_USED=() N_USERS=()
P_NAME=() P_WDIR=() P_CFG=() P_RUN=() P_TOT=() P_SVCS=()
D_TYPE=(Images Containers "Local Volumes" "Build Cache")
D_TOTAL=() D_ACTIVE=() D_SIZE=() D_RECL=()

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# The current context, without forking `docker context show` (~1.6 s on
# Windows): DOCKER_CONTEXT, then DOCKER_HOST, then the CLI's config.json.
docker_context() {
	local f line
	CTX=${DOCKER_CONTEXT:-}
	[[ -n $CTX ]] && return 0
	if [[ -n ${DOCKER_HOST:-} ]]; then
		CTX=$DOCKER_HOST
		return 0
	fi
	CTX=default
	f="${DOCKER_CONFIG:-${HOME:-}/.docker}/config.json"
	[[ -r $f ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		case $line in
		*'"currentContext"'*)
			line=${line#*'"currentContext"'}
			line=${line#*'"'}
			line=${line%%'"'*}
			[[ -n $line ]] && CTX=$line
			return 0
			;;
		esac
	done <"$f"
	return 0
}

# --- Background jobs ------------------------------------------------------------
# Every docker call costs 1-2 s on Windows (`docker info` 7 s), so a refresh
# runs as background jobs behind the busy spinner (DESIGN.md §5), and the
# calls inside a job run in parallel. Phase 1 (scan_job) reads what the list
# needs; phase 2 (extra_job) adds `system df` and `stats`, the slow ones.
job_dir() { # -> JD, a scratch dir for one job (inside the lib's BG_DIR when set)
	if [[ -n ${BG_OUT:-} ]]; then
		JD="$BG_OUT.w"
		mkdir -p -- "$JD" 2>/dev/null && return 0
	fi
	JD=$(mktemp -d "${TMPDIR:-/tmp}/dkm.XXXXXX" 2>/dev/null) || return 1
}

emit() { # tag file : print each line of file prefixed with "tag|"
	local line
	[[ -r $2 ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		[[ -n $line ]] && printf '%s|%s\n' "$1" "$line"
	done <"$2"
}

compose_probe() { # -> "docker compose|ver", "docker-compose|ver" or nothing
	local v
	if v=$(dk compose version --short 2>/dev/null) && [[ -n $v ]]; then
		printf 'docker compose|%s\n' "${v%$'\r'}"
	elif command -v docker-compose >/dev/null 2>&1 &&
		v=$(docker-compose version --short 2>/dev/null) && [[ -n $v ]]; then
		printf 'docker-compose|%s\n' "${v%$'\r'}"
	fi
}

# Phase 1. Prints for scan_apply:
#   E|down|message   or   E|missing|message     (engine not usable; nothing else)
#   K|ok                                        (the engine answered)
#   F|  then  I|version|os/arch  P|compose command|compose version   (full only)
#   C|… M|… V|… N|…  one line per container, image, volume, network
# Each docker.exe launch costs 1-6 s from Git Bash on Windows, and in parallel
# they finish 2-3x sooner than in a row. `docker ps` doubles as the
# reachability check; the version and the compose probe only run on a full
# scan (the first one, after the engine was down, after a context switch).
scan_job() { # full (1/0)
	local o rc=1 line=""
	if ! command -v docker >/dev/null 2>&1; then
		printf 'E|missing|docker CLI not found on PATH\n'
		return 0
	fi
	job_dir || {
		printf 'E|down|cannot create a temporary directory\n'
		return 0
	}
	o="$JD/s"
	(
		dk ps -a --no-trunc --format "$F_C" >"$o.c" 2>"$o.e"
		printf '%s\n' "$?" >"$o.r"
	) &
	dk images --format "$F_I" >"$o.i" 2>/dev/null &
	dk volume ls --format "$F_V" >"$o.l" 2>/dev/null &
	dk network ls --no-trunc --format "$F_N" >"$o.n" 2>/dev/null &
	if [[ ${1:-1} == 1 ]]; then
		dk version --format '{{.Server.Version}}|{{.Server.Os}}/{{.Server.Arch}}' >"$o.v" 2>/dev/null &
		compose_probe >"$o.p" 2>/dev/null &
	fi
	wait
	[[ -r $o.r ]] && read -r rc <"$o.r"
	if [[ $rc != 0 ]]; then
		if [[ -r $o.e ]]; then
			while IFS= read -r line || [[ -n $line ]]; do
				line=${line%$'\r'}
				[[ -n $line ]] && break
			done <"$o.e"
		fi
		printf 'E|down|%s\n' "${line:-Docker engine not reachable}"
	else
		printf 'K|ok\n'
		if [[ ${1:-1} == 1 ]]; then
			printf 'F|\n'
			emit I "$o.v"
			emit P "$o.p"
		fi
		emit C "$o.c"
		emit M "$o.i"
		emit V "$o.l"
		emit N "$o.n"
	fi
	[[ $JD == */dkm.* ]] && rm -rf -- "$JD"
	return 0
}

# Phase 2: D|… per `system df` row, S|… per running container's stats.
extra_job() { # running-container count
	local o
	job_dir || return 0
	o="$JD/x"
	dk system df --format "$F_D" >"$o.d" 2>/dev/null &
	if ((${1:-0} > 0)); then
		dk stats --no-stream --no-trunc --format "$F_S" >"$o.s" 2>/dev/null &
	fi
	wait
	emit D "$o.d"
	emit S "$o.s"
	[[ $JD == */dkm.* ]] && rm -rf -- "$JD"
	return 0
}

# A quick action (start, stop, …) run behind the spinner: "R|rc", then output.
act_job() { # cmd...
	local out rc
	out=$("$@" 2>&1)
	rc=$?
	printf 'R|%s\n%s\n' "$rc" "$out"
}

stop_paused() { # id : a paused container must be resumed before it can stop
	dk unpause "$1" >/dev/null 2>&1
	dk stop "$1"
}

# --- Applying job output (fork-free) --------------------------------------------
scan_apply() { # stdin: scan_job output -> every list, then the derived counts
	local tag a b c d e f g h i j k l m n got=0
	C_ID=() C_FULL=() C_NAME=() C_STATE=() C_IMAGE=() C_STATUS=() C_PORTS=()
	C_PROJ=() C_WDIR=() C_CFG=() C_SVC=() C_AGE=() C_NETS=() C_MNT=() C_CMD=()
	I_ID=() I_REPO=() I_TAG=() I_SIZE=() I_AGE=()
	V_NAME=() V_DRV=() V_MP=() V_PROJ=()
	N_ID=() N_NAME=() N_DRV=() N_SCOPE=() N_INT=()
	ENGINE=ok ENGINE_ERR=""
	while IFS='|' read -r tag a b c d e f g h i j k l m n; do
		case $tag in
		E)
			ENGINE=$a ENGINE_ERR=$b ENGINE_VER="…" got=1
			;;
		K) got=1 ;;
		F) # a full scan: version and compose are re-read, not cached
			COMPOSE_CMD="" COMPOSE_VER="" ENGINE_VER="?" ENGINE_OS=""
			;;
		I)
			ENGINE_VER=${a:-?} ENGINE_OS=$b
			;;
		P)
			COMPOSE_CMD=$a COMPOSE_VER=$b
			;;
		C)
			C_FULL+=("$a")
			C_ID+=("${a:0:12}")
			C_NAME+=("$b")
			C_STATE+=("$c")
			C_IMAGE+=("$d")
			C_STATUS+=("$e")
			C_PORTS+=("$f")
			C_PROJ+=("$g")
			C_WDIR+=("$h")
			C_CFG+=("$i")
			C_SVC+=("$j")
			C_AGE+=("$k")
			C_NETS+=("$l")
			C_MNT+=("$m")
			n=${n#\"}
			C_CMD+=("${n%\"}")
			;;
		M)
			I_ID+=("$a")
			I_REPO+=("$b")
			I_TAG+=("$c")
			I_SIZE+=("$d")
			I_AGE+=("$e")
			;;
		V)
			V_NAME+=("$a")
			V_DRV+=("$b")
			V_MP+=("$c")
			V_PROJ+=("$d")
			;;
		N)
			N_ID+=("${a:0:12}")
			N_NAME+=("$b")
			N_DRV+=("$c")
			N_SCOPE+=("$d")
			N_INT+=("$e")
			;;
		esac
	done
	((got)) || return 1
	derive
	return 0
}

has_item() { # list item : 0 when item is one of the comma-separated list
	[[ ",$1," == *",$2,"* ]]
}

# Usage counts and compose projects, computed from the container list.
derive() {
	local i j n=${#C_ID[@]} cnt names ref k
	NRUN=0
	C_CPU=() C_MEM=() C_MEMP=() C_NETIO=() C_BLK=() C_PIDS=()
	for ((i = 0; i < n; i++)); do
		[[ ${C_STATE[$i]} == running ]] && NRUN=$((NRUN + 1))
		C_CPU[i]="" C_MEM[i]="" C_MEMP[i]="" C_NETIO[i]="" C_BLK[i]="" C_PIDS[i]=""
	done

	I_USED=() I_USERS=()
	for ((i = 0; i < ${#I_ID[@]}; i++)); do
		cnt=0 names=""
		ref="${I_REPO[$i]}:${I_TAG[$i]}"
		for ((j = 0; j < n; j++)); do
			case ${C_IMAGE[$j]} in
			"$ref" | "${I_ID[$i]}"* | "sha256:${I_ID[$i]}"*) ;;
			"${I_REPO[$i]}") [[ ${I_TAG[$i]} == latest ]] || continue ;;
			*) continue ;;
			esac
			cnt=$((cnt + 1))
			names+="${names:+,}${C_NAME[$j]}"
		done
		I_USED+=("$cnt")
		I_USERS+=("$names")
	done

	V_USED=() V_USERS=()
	for ((i = 0; i < ${#V_NAME[@]}; i++)); do
		cnt=0 names=""
		for ((j = 0; j < n; j++)); do
			has_item "${C_MNT[$j]}" "${V_NAME[$i]}" || continue
			cnt=$((cnt + 1))
			names+="${names:+,}${C_NAME[$j]}"
		done
		V_USED+=("$cnt")
		V_USERS+=("$names")
	done

	N_USED=() N_USERS=()
	for ((i = 0; i < ${#N_NAME[@]}; i++)); do
		cnt=0 names=""
		for ((j = 0; j < n; j++)); do
			has_item "${C_NETS[$j]}" "${N_NAME[$i]}" || continue
			cnt=$((cnt + 1))
			names+="${names:+,}${C_NAME[$j]}"
		done
		N_USED+=("$cnt")
		N_USERS+=("$names")
	done

	P_NAME=() P_WDIR=() P_CFG=() P_RUN=() P_TOT=() P_SVCS=()
	for ((j = 0; j < n; j++)); do
		[[ -n ${C_PROJ[$j]} ]] || continue
		k=-1
		for ((i = 0; i < ${#P_NAME[@]}; i++)); do
			[[ ${P_NAME[$i]} == "${C_PROJ[$j]}" ]] && k=$i && break
		done
		if ((k < 0)); then
			k=${#P_NAME[@]}
			P_NAME+=("${C_PROJ[$j]}")
			P_WDIR+=("${C_WDIR[$j]}")
			P_CFG+=("${C_CFG[$j]}")
			P_RUN+=(0)
			P_TOT+=(0)
			P_SVCS+=("")
		fi
		P_TOT[k]=$((P_TOT[k] + 1))
		[[ ${C_STATE[$j]} == running ]] && P_RUN[k]=$((P_RUN[k] + 1))
		P_SVCS[k]+="$j "
	done
}

extra_apply() { # stdin: extra_job output -> disk usage rows and live stats
	local tag a b c d e f g i
	D_TOTAL=() D_ACTIVE=() D_SIZE=() D_RECL=()
	while IFS='|' read -r tag a b c d e f g; do
		case $tag in
		D)
			for ((i = 0; i < ${#D_TYPE[@]}; i++)); do
				[[ ${D_TYPE[$i]} == "$a" ]] || continue
				D_TOTAL[i]=$b D_ACTIVE[i]=$c D_SIZE[i]=$d D_RECL[i]=$e
				break
			done
			;;
		S)
			for ((i = 0; i < ${#C_FULL[@]}; i++)); do
				[[ ${C_FULL[$i]} == "$a"* ]] || continue
				C_CPU[i]=$b C_MEM[i]=$c C_MEMP[i]=$d C_NETIO[i]=$e C_BLK[i]=$f C_PIDS[i]=$g
				break
			done
			;;
		esac
	done
	return 0
}

act_apply() { # BG_OUT of act_job -> a toast with the result
	local rc="" line last="" tag
	{
		IFS='|' read -r tag rc
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			[[ -n $line ]] && last=$line
		done
	} <"$BG_OUT"
	if [[ $rc == 0 ]]; then
		toast "✔ $ACT_OK" "$GR"
	else
		toast "✖ ${last:-failed (code ${rc:-?})}" "$RE"
	fi
}

# --- Job control (main loop side) -----------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	local full=0 # version + compose probe only when they are unknown or stale
	[[ $ENGINE != ok || $ENGINE_VER == "…" ]] && full=1
	BUSY_MSG="reading Docker state…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	bg_start scan_job "$full" && return 0
	JOB="" # no temp dir for a job: read in the foreground instead
	scan_apply <<EOF
$(scan_job "$full")
EOF
	LOADED=1
	build_list
}

start_extra() {
	EXTRA_PENDING=1
	BUSY_MSG="measuring disk usage and stats…"
	JOB=extra
	bg_start extra_job "$NRUN" || {
		JOB=""
		EXTRA_PENDING=0
	}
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
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			LOADED=1
			build_list
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
			EXTRA_PENDING=0
			[[ $ENGINE == ok ]] && start_extra
		else
			LOADED=1
			build_list
			toast "could not read Docker state — press r to retry" "$RE"
		fi
		;;
	extra)
		((rc == 0)) && extra_apply <"$BG_OUT"
		EXTRA_PENDING=0
		build_list
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

action_busy() { # 0 (and a toast) while a quick action is still running
	[[ $JOB == act ]] || return 1
	toast "wait — ${BUSY_MSG}" "$YE"
	return 0
}

quick() { # busy-label ok-toast cmd... : run a short action behind the spinner
	action_busy && return 0
	BUSY_MSG=$1
	ACT_OK=$2
	shift 2
	JOB=act
	toast "" ""
	bg_start act_job "$@" || {
		JOB=""
		toast "cannot start a background job" "$RE"
	}
}

# --- Lists ------------------------------------------------------------------
dot_of() { # state code -> DC (color) and DG (glyph): g y r d
	case $1 in
	g) DC=$GR DG="●" ;;
	y) DC=$YE DG="●" ;;
	r) DC=$RE DG="●" ;;
	*) DC=$DI DG="○" ;;
	esac
}

ctr_code() { # container state -> SC (g y r d)
	case $1 in
	running) SC=g ;;
	paused | restarting | removing) SC=y ;;
	dead) SC=r ;;
	*) SC=d ;;
	esac
}

recl_short() { # "2.606GB (48%)" -> RS "2.606GB"
	RS=${1%% (*}
}

add_row() { # index name status code aux hay
	local mk=0
	# Marks count even when the search hides the row: a bulk action acts on
	# every marked item of the sheet, and the footer says how many that is.
	item_key "$SHEET" "$1"
	if [[ -n $IK && $MARKS == *" $IK "* ]]; then
		mk=1
		NMARK=$((NMARK + 1))
	fi
	if [[ -n $QUERY ]]; then
		[[ $6 == *"$QUERY"* ]] || return 0
	fi
	F_MK+=("$mk")
	F_IDX+=("$1")
	F_NAME+=("$2")
	F_ST+=("$3")
	F_DC+=("$4")
	F_AUX+=("$5")
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i n aux st code nm nocase=0
	CNT=("${#C_ID[@]}" "${#I_ID[@]}" "${#V_NAME[@]}" "${#N_NAME[@]}" "${#P_NAME[@]}" "$((${#D_TYPE[@]} + 2))")
	# Bash 3.2 has no lowercase expansion; nocasematch does the same job and
	# is restored right after the loop.
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if [[ $ENGINE == ok ]]; then
		case $SHEET in
		0)
			for ((i = 0; i < ${#C_ID[@]}; i++)); do
				ctr_code "${C_STATE[$i]}"
				aux="-"
				if [[ ${C_STATE[$i]} == running ]]; then
					if ((EXTRA_PENDING)); then aux="…"; else aux=${C_CPU[$i]:--}; fi
				fi
				add_row "$i" "${C_NAME[$i]}" "${C_STATE[$i]}" "$SC" "$aux" \
					"${C_NAME[$i]} ${C_IMAGE[$i]} ${C_ID[$i]} ${C_STATUS[$i]} ${C_PROJ[$i]} ${C_PORTS[$i]}"
			done
			;;
		1)
			for ((i = 0; i < ${#I_ID[@]}; i++)); do
				if [[ ${I_REPO[$i]} == "<none>" ]]; then
					nm="<none> ${I_ID[$i]}" st=dangling code=y
				else
					nm="${I_REPO[$i]}:${I_TAG[$i]}" st=unused code=d
				fi
				((I_USED[i] > 0)) && st="in use" code=g
				add_row "$i" "$nm" "$st" "$code" "${I_SIZE[$i]}" "$nm ${I_ID[$i]} $st"
			done
			;;
		2)
			for ((i = 0; i < ${#V_NAME[@]}; i++)); do
				st=unused code=d
				((V_USED[i] > 0)) && st="in use" code=g
				add_row "$i" "${V_NAME[$i]}" "$st" "$code" "${V_DRV[$i]}" \
					"${V_NAME[$i]} ${V_PROJ[$i]} ${V_USERS[$i]} $st"
			done
			;;
		3)
			for ((i = 0; i < ${#N_NAME[@]}; i++)); do
				st=unused code=d
				case ${N_NAME[$i]} in bridge | host | none) st=built-in ;; esac
				((N_USED[i] > 0)) && st="in use" code=g
				add_row "$i" "${N_NAME[$i]}" "$st" "$code" "${N_DRV[$i]}" \
					"${N_NAME[$i]} ${N_DRV[$i]} ${N_USERS[$i]} $st"
			done
			;;
		4)
			for ((i = 0; i < ${#P_NAME[@]}; i++)); do
				if ((P_RUN[i] == 0)); then
					st=stopped code=d
				elif ((P_RUN[i] < P_TOT[i])); then
					st=partial code=y
				else
					st=running code=g
				fi
				add_row "$i" "${P_NAME[$i]}" "$st" "$code" "${P_RUN[$i]}/${P_TOT[$i]}" \
					"${P_NAME[$i]} ${P_WDIR[$i]} $st"
			done
			;;
		5)
			n=${#D_TYPE[@]}
			for ((i = 0; i < n; i++)); do
				if ((EXTRA_PENDING)) || [[ -z ${D_SIZE[$i]:-} ]]; then
					st="…" code=d aux="…"
					((EXTRA_PENDING)) || st="-" aux="-"
				else
					recl_short "${D_RECL[$i]}"
					st=$RS aux=${D_SIZE[$i]}
					code=y
					[[ $RS == 0B ]] && code=d
				fi
				add_row "$i" "${D_TYPE[$i]}" "$st" "$code" "$aux" "${D_TYPE[$i]} prune"
			done
			add_row "$n" "Container logs" "on demand" y "" "container logs clear truncate"
			add_row "$((n + 1))" "Everything unused" "prune" y "" "everything system prune"
			;;
		esac
	fi
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_IDX[@]}
	if ((COUNT == 0)); then
		SEL=0
		OFF=0
	else
		((SEL >= COUNT)) && SEL=$((COUNT - 1))
		((SEL < 0)) && SEL=0
	fi
	return 0
}

set_sheet() { # sheet number
	SEL_MEM[SHEET]=$SEL
	MARKS=" " # marks belong to one sheet; switching drops them
	SHEET=$1
	SEL=${SEL_MEM[$1]:-0}
	OFF=0
	build_list
}

cycle_sheet() { # +1 / -1
	set_sheet $(((SHEET + $1 + SHEETS) % SHEETS))
}

sel_gi() { # -> GI, the selected item's index in its sheet's arrays; 1 when none
	((COUNT > 0)) || return 1
	GI=${F_IDX[$SEL]}
}

# --- Marks: multi-select for bulk actions ------------------------------------
# Marks are kept by identity, not by row, so they survive a rescan and a
# search. MARKS is " key1 key2 " (keys never contain spaces).
MARKS=" "
NMARK=0
F_MK=()
MG=()

item_key() { # sheet index -> IK, the item's stable identity ("" = not markable)
	case $1 in
	0) IK=${C_FULL[$2]:-} ;;
	1)
		if [[ ${I_REPO[$2]:-} == "<none>" ]]; then
			IK=${I_ID[$2]:-}
		else
			IK="${I_REPO[$2]:-}:${I_TAG[$2]:-}"
		fi
		;;
	2) IK=${V_NAME[$2]:-} ;;
	3) IK=${N_ID[$2]:-} ;;
	*) IK="" ;;
	esac
}

clear_marks() { # after a bulk action: no marks, and the count says so at once
	MARKS=" "
	build_list
}

marked_list() { # -> MG, indices of marked items on this sheet; 1 when none
	MG=()
	[[ $MARKS == " " ]] && return 1
	local i
	for ((i = 0; i < ${CNT[$SHEET]}; i++)); do
		item_key "$SHEET" "$i"
		[[ -n $IK && $MARKS == *" $IK "* ]] && MG+=("$i")
	done
	((${#MG[@]} > 0))
}

can_mark() {
	((SHEET <= 3)) && return 0
	not_here Space "marking works on containers, images, volumes, networks"
	return 1
}

toggle_mark() { # Space: mark/unmark the selection, then move down
	need_engine || return
	can_mark || return
	sel_gi || return
	item_key "$SHEET" "$GI"
	if [[ $MARKS == *" $IK "* ]]; then MARKS=${MARKS/ $IK / }; else MARKS+="$IK "; fi
	move_sel 1
	build_list
}

mark_all() { # a: mark every shown row, or clear the marks when all are marked
	need_engine || return
	can_mark || return
	local k all=1
	for ((k = 0; k < COUNT; k++)); do
		item_key "$SHEET" "${F_IDX[$k]}"
		[[ $MARKS == *" $IK "* ]] || {
			all=0
			break
		}
	done
	if ((all)); then
		MARKS=" "
	else
		for ((k = 0; k < COUNT; k++)); do
			item_key "$SHEET" "${F_IDX[$k]}"
			[[ $MARKS == *" $IK "* ]] || MARKS+="$IK "
		done
	fi
	build_list
}

kb_human() { # KB -> KBH, e.g. 1.4M ("-" for a negative value)
	local kb=$1
	if ((kb < 0)); then
		KBH="-"
	elif ((kb < 1024)); then
		KBH="${kb}K"
	elif ((kb < 1048576)); then
		KBH="$((kb / 1024)).$(((kb % 1024) * 10 / 1024))M"
	else
		KBH="$((kb / 1048576)).$(((kb % 1048576) * 10 / 1048576))G"
	fi
}

name_of() { # full container id -> NM, its name (the id when unknown)
	local i
	NM=${1:0:12}
	for ((i = 0; i < ${#C_FULL[@]}; i++)); do
		[[ ${C_FULL[$i]} == "$1" ]] && NM=${C_NAME[$i]} && return 0
	done
}

# --- Container logs ------------------------------------------------------------
# Docker keeps each container's log in its data dir, which on Docker Desktop
# sits inside the engine's VM where no host tool can reach it. A short-lived
# alpine container that mounts <data root>/containers can, on every platform:
# it measures `*-json.log*` (json-file driver) and `local-logs/` (local
# driver), and on "clear" empties the live file and deletes rotated ones.
# The engine keeps appending to the emptied file, so `docker logs` and new
# output keep working (verified with both drivers on Docker 29).
LOG_ROOT=""
LOG_IMAGE=${DOCKER_TOOL_HELPER_IMAGE:-alpine}
LOG_SH='mode=$1; shift
[ "$1" = all ] && set -- $(ls /c)
for id in "$@"; do
	d=/c/$id
	[ -d "$d" ] || continue
	kb=$(du -sk "$d"/*-json.log* "$d"/local-logs 2>/dev/null | awk "{ s += \$1 } END { print s + 0 }")
	if [ "$mode" = clear ]; then
		for f in "$d"/*-json.log "$d"/local-logs/container.log; do
			[ -f "$f" ] && : > "$f"
		done
		rm -f "$d"/*-json.log.* "$d"/local-logs/container.log.*
	fi
	echo "$id $kb"
done'

log_root() { # -> LOG_ROOT, the engine's data dir (asked once: docker info is slow)
	[[ -n $LOG_ROOT ]] && return 0
	LOG_ROOT=$(dk info --format '{{.DockerRootDir}}' 2>/dev/null)
	LOG_ROOT=${LOG_ROOT%$'\r'}
	[[ $LOG_ROOT == /* ]] || LOG_ROOT=/var/lib/docker
}

log_helper() { # size|clear ids...|all -> "fullid kb" lines
	dk run --rm --network none --log-driver none \
		-v "$LOG_ROOT/containers:/c" "$LOG_IMAGE" sh -c "$LOG_SH" sh "$@"
}

# --- Rendering (fork-free) --------------------------------------------------
ralign_to() { # var text width : right-align text (cells counted as characters)
	local _t=$2 _w=$3 _p
	((${#_t} > _w)) && _t="${_t:0:$((_w - 1))}…"
	spaces_to _p $((_w - ${#_t}))
	printf -v "$1" '%s%s' "$_p" "$_t"
}

LR=""
list_row() { # filtered index -> LR, exactly the left pane width
	local i=$1 nm st sz=""
	fit_to nm "${F_NAME[$i]}" "$NAMEW"
	ralign_to st "${F_ST[$i]}" 10
	dot_of "${F_DC[$i]}"
	local sc=$DC
	[[ ${F_DC[$i]} == d ]] && sc=$DI
	((SHOW_AUX)) && ralign_to sz "${F_AUX[$i]}" 7
	local ms=" " mu=" " # the mark sits in the gap after the selection bar
	if ((F_MK[i])); then
		ms="${A}✔${R}${SB}"
		mu="${A}✔${R}"
	fi
	if ((i == SEL)); then
		LR="${SB}${A}▌${R}${SB}${ms}${DC}${DG}${R}${SB} ${B}${TX}${nm}${R}${SB} ${sc}${st}${R}"
		((SHOW_AUX)) && LR+="${SB} ${DI}${sz}${R}"
	else
		LR=" ${mu}${DC}${DG}${R} ${TX}${nm}${R} ${sc}${st}${R}"
		((SHOW_AUX)) && LR+=" ${DI}${sz}${R}"
	fi
}

prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=open
	if [[ $ENGINE != ok ]]; then
		PRIM=retry
		[[ $ENGINE == down ]] && PRIM="start engine"
		return
	fi
	if ! sel_gi; then
		PRIM=new
		((SHEET >= 4)) && PRIM=refresh
		return
	fi
	case $SHEET in
	0)
		case ${C_STATE[$GI]} in
		running) PRIM=shell ;;
		paused) PRIM=resume ;;
		*) PRIM=start ;;
		esac
		;;
	1) PRIM=run ;;
	2 | 3) PRIM=inspect ;;
	4) if ((P_RUN[GI] > 0)); then PRIM=logs; else PRIM=up; fi ;;
	5)
		PRIM=prune
		((GI == ${#D_TYPE[@]})) && PRIM="clear logs"
		;;
	esac
}

# Detail pane helpers. det_field/det_head come from lib/tui.sh.
dl_wrap() { # color text : word-wrap text into DL at DET_W
	local line="" word
	for word in $2; do
		if ((${#line} == 0)); then
			line=$word
		elif ((${#line} + 1 + ${#word} <= DET_W)); then
			line+=" $word"
		else
			DL+=("$1${line}${R}")
			line=$word
		fi
	done
	[[ -n $line ]] && DL+=("$1${line}${R}")
}

det_list() { # label list sep : one row per item, at most 3, then "(+n more)"
	local lbl=$1 s=$2 sep=$3 item n=0 more=0
	[[ -n $s ]] || {
		det_field "$lbl" "-"
		return
	}
	while [[ -n $s ]]; do
		item=${s%%"$sep"*}
		if [[ $item == "$s" ]]; then s=""; else s=${s#*"$sep"}; fi
		[[ -n $item ]] || continue
		if ((n < 3)); then
			det_field "$lbl" "$item"
			lbl=""
		else
			more=$((more + 1))
		fi
		n=$((n + 1))
	done
	((more)) && det_field "" "(+$more more)"
	return 0
}

det_state() { # code text : the colored state row
	local lbl
	dot_of "$1"
	printf -v lbl '%-9s' "state"
	DL+=("${DI}${lbl}${R}${DC}${DG} $2${R}")
}

dl_keys() { # "k|action"... : key hints, wrapped to DET_W
	local p k a line="" plain="" piece pp
	for p in "$@"; do
		k=${p%%|*}
		a=${p#*|}
		piece="${B}${k}${R}${DI} ${a}${R}"
		pp="$k $a"
		if [[ -z $plain ]]; then
			line=$piece plain=$pp
		elif ((${#plain} + 3 + ${#pp} <= DET_W)); then
			line+="${DI} · ${R}${piece}"
			plain+=" · $pp"
		else
			DL+=("$line")
			line=$piece plain=$pp
		fi
	done
	[[ -n $plain ]] && DL+=("$line")
}

dl_cta() { # code text action : the "● ready · Enter to …" line
	dot_of "$1"
	DL+=("${DC}${DG}${R}${TX} $2${R}  ${DI}·${R}  ${B}Enter${R}${DI} $3${R}")
}

ports_clean() { # ports -> PC, without IPv6 twins of IPv4 bindings
	local s=$1 item out=""
	while [[ -n $s ]]; do
		item=${s%%, *}
		if [[ $item == "$s" ]]; then s=""; else s=${s#*, }; fi
		if [[ $item == "[::]:"* && ", $1, " == *", 0.0.0.0:${item#\[::\]:}, "* ]]; then
			continue
		fi
		out+="${out:+, }$item"
	done
	PC=$out
}

det_engine() {
	case $ENGINE in
	pending)
		det_head "Docker"
		DL+=("${TX}Reading Docker state…${R}")
		;;
	missing)
		det_head "docker not found"
		dl_wrap "$TX" "The docker CLI is not on PATH. Install Docker Desktop or Docker Engine, open a new terminal, then press r."
		DL+=("")
		DL+=("${DI}docs.docker.com/get-docker${R}")
		;;
	*)
		det_head "engine offline"
		dl_wrap "$TX" "The Docker engine is not reachable. Start Docker Desktop or the docker service, then press r."
		DL+=("")
		[[ -n $ENGINE_ERR ]] && dl_wrap "$DI" "$ENGINE_ERR"
		DL+=("")
		dl_cta r "offline" "try to start it"
		;;
	esac
}

det_empty() {
	local -a what=(containers images volumes networks "compose projects" "rows")
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	DL+=("${DI}no ${what[$SHEET]}${R}")
	DL+=("")
	case $SHEET in
	0) dl_keys "i|run a new container" ;;
	1) dl_keys "i|pull an image" ;;
	2 | 3) dl_keys "i|create one" ;;
	4) dl_wrap "$TX" "Projects appear here once docker compose has started their containers." ;;
	esac
}

det_container() {
	local i=$1 st=${C_STATE[$1]}
	det_head "${C_NAME[$i]}"
	det_field image "${C_IMAGE[$i]}"
	det_field id "${C_ID[$i]}"
	ctr_code "$st"
	det_state "$SC" "$st"
	det_field status "${C_STATUS[$i]}"
	ports_clean "${C_PORTS[$i]}"
	det_list ports "$PC" ", "
	[[ -n ${C_PROJ[$i]} ]] && det_field compose "${C_PROJ[$i]}${C_SVC[$i]:+ / ${C_SVC[$i]}}"
	det_field created "${C_AGE[$i]}"
	if [[ $st == running ]]; then
		if ((EXTRA_PENDING)); then
			det_field cpu "…"
			det_field memory "…"
		elif [[ -n ${C_CPU[$i]} ]]; then
			det_field cpu "${C_CPU[$i]} · ${C_PIDS[$i]} pids"
			det_field memory "${C_MEM[$i]} (${C_MEMP[$i]})"
			det_field net "${C_NETIO[$i]}"
			det_field disk "${C_BLK[$i]}"
		fi
	fi
	det_list network "${C_NETS[$i]}" ","
	det_list mounts "${C_MNT[$i]}" ","
	det_field command "${C_CMD[$i]}"
	cta_mark
	case $st in
	running)
		dl_cta g running "shell"
		dl_keys "t|stop" "R|restart" "p|pause" "L|logs" "x|clear logs" "v|inspect" "K|kill" "d|remove" "Space|mark"
		;;
	paused)
		dl_cta y paused "resume"
		dl_keys "t|stop" "L|logs" "x|clear logs" "v|inspect" "K|kill" "d|remove" "Space|mark"
		;;
	*)
		dl_cta d "$st" "start"
		dl_keys "L|logs" "x|clear logs" "v|inspect" "d|remove" "Space|mark"
		;;
	esac
}

det_image() {
	local i=$1 code=d st=unused
	if [[ ${I_REPO[$i]} == "<none>" ]]; then
		det_head "<none> ${I_ID[$i]}"
		code=y st=dangling
	else
		det_head "${I_REPO[$i]}:${I_TAG[$i]}"
	fi
	((I_USED[i] > 0)) && code=g st="in use"
	det_field repo "${I_REPO[$i]}"
	det_field tag "${I_TAG[$i]}"
	det_field id "${I_ID[$i]}"
	det_field size "${I_SIZE[$i]}"
	det_field created "${I_AGE[$i]}"
	det_state "$code" "$st"
	det_list "used by" "${I_USERS[$i]}" ","
	cta_mark
	dl_cta "$code" "$st" "run a container"
	dl_keys "i|pull" "H|history" "v|inspect" "d|remove" "c|prune" "Space|mark"
}

det_volume() {
	local i=$1 code=d st=unused
	det_head "${V_NAME[$i]}"
	((V_USED[i] > 0)) && code=g st="in use"
	det_field driver "${V_DRV[$i]}"
	det_field mount "${V_MP[$i]}"
	[[ -n ${V_PROJ[$i]} ]] && det_field compose "${V_PROJ[$i]}"
	det_state "$code" "$st"
	det_list "used by" "${V_USERS[$i]}" ","
	cta_mark
	dl_cta "$code" "$st" "inspect"
	dl_keys "i|create" "d|remove" "c|prune" "Space|mark"
}

det_network() {
	local i=$1 code=d st=unused
	det_head "${N_NAME[$i]}"
	case ${N_NAME[$i]} in bridge | host | none) st=built-in ;; esac
	((N_USED[i] > 0)) && code=g st="in use"
	det_field id "${N_ID[$i]}"
	det_field driver "${N_DRV[$i]}"
	det_field scope "${N_SCOPE[$i]}"
	det_field internal "${N_INT[$i]}"
	det_state "$code" "$st"
	det_list members "${N_USERS[$i]}" ","
	cta_mark
	dl_cta "$code" "$st" "inspect"
	case ${N_NAME[$i]} in
	bridge | host | none) dl_keys "i|create" "c|prune" ;;
	*) dl_keys "i|create" "d|remove" "c|prune" "Space|mark" ;;
	esac
}

det_compose() {
	local i=$1 code=g st=running j
	det_head "${P_NAME[$i]}"
	if ((P_RUN[i] == 0)); then
		code=d st=stopped
	elif ((P_RUN[i] < P_TOT[i])); then
		code=y st=partial
	fi
	det_state "$code" "$st · ${P_RUN[$i]}/${P_TOT[$i]} running"
	det_field dir "${P_WDIR[$i]}"
	det_list files "${P_CFG[$i]}" ","
	local lbl svc first=services
	for j in ${P_SVCS[$i]}; do
		ctr_code "${C_STATE[$j]}"
		dot_of "$SC"
		printf -v lbl '%-9s' "$first"
		first=""
		svc="${C_SVC[$j]:-${C_NAME[$j]}}"
		DL+=("${DI}${lbl}${R}${DC}${DG}${R} ${TX}${svc}${R} ${DI}${C_STATE[$j]}${R}")
	done
	cta_mark
	if [[ -z $COMPOSE_CMD ]]; then
		DL+=("${YE}compose not found${R}${DI} — install the plugin${R}")
		return
	fi
	if ((P_RUN[i] > 0)); then
		dl_cta "$code" "$st" "logs"
		dl_keys "t|stop" "R|restart" "p|pull" "v|config" "d|down"
	else
		dl_cta d stopped "up -d"
		dl_keys "L|logs" "p|pull" "v|config" "d|down"
	fi
}

det_system() {
	local i=$1 n=${#D_TYPE[@]} act=prune
	if ((i == n)); then
		det_head "Container logs"
		dl_wrap "$TX" "The log files Docker keeps for every container (json-file and local drivers). Sizes are measured on demand by a short-lived alpine container, then you confirm before anything is emptied."
		act="measure + clear"
	elif ((i > n)); then
		det_head "Everything unused"
		dl_wrap "$TX" "docker system prune: stopped containers, unused networks, dangling images and build cache. Asks about all unused images, volumes and a minimum age."
	else
		det_head "${D_TYPE[$i]}"
		if ((EXTRA_PENDING)); then
			det_field total "…"
			det_field size "…"
		else
			det_field total "${D_TOTAL[$i]:--}"
			det_field active "${D_ACTIVE[$i]:--}"
			det_field size "${D_SIZE[$i]:--}"
			det_field reclaim "${D_RECL[$i]:--}"
		fi
	fi
	DL+=("")
	det_field engine "$ENGINE_VER${ENGINE_OS:+ ($ENGINE_OS)}"
	det_field context "$CTX"
	det_field compose "${COMPOSE_VER:-not found}"
	cta_mark
	dl_cta y reclaim "$act"
	dl_keys "x|clear all logs" "v|engine info" "S|live stats" "X|context"
}

CTA_AT=-1
cta_mark() { # the action hints start here: a blank line, then the hints
	CTA_AT=${#DL[@]}
	DL+=("")
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $ENGINE != ok ]]; then
		det_engine
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_container "$GI" ;;
	1) det_image "$GI" ;;
	2) det_volume "$GI" ;;
	3) det_network "$GI" ;;
	4) det_compose "$GI" ;;
	5) det_system "$GI" ;;
	esac
	# Too tall for the pane: drop fields from the middle, never the caption or
	# the action hints at the bottom (they are what the user acts on).
	local h=${1:-0} n=${#DL[@]} keep i
	((h > 0 && n > h && CTA_AT > 0)) || return 0
	keep=$((h - (n - CTA_AT)))
	((keep < 3)) && keep=3
	((keep >= CTA_AT)) && return 0
	local -a out=()
	for ((i = 0; i < keep; i++)); do out+=("${DL[$i]}"); done
	for ((i = CTA_AT; i < n; i++)); do out+=("${DL[$i]}"); done
	DL=("${out[@]}")
}

# Sheet tabs (DESIGN.md §5), shared by both layouts: TB / TBP / TAB_HITS.
# Six sheets need one more degrade step than the agents tool: at 40 columns
# only the active tab keeps its label and the others show their number.
build_tabs() {
	local -a full=(CONTAINERS IMAGES VOLUMES NETWORKS COMPOSE SYSTEM) abbr=(CTRS IMGS VOLS NETS COMP SYS)
	local style i label x no cnt
	for style in counts abbr numbered bare active; do
		TB="  "
		TBP="  "
		TAB_HITS=()
		x=2
		for ((i = 0; i < SHEETS; i++)); do
			no="0$((i + 1))"
			cnt=""
			if ((i < 5)); then
				cnt=${CNT[$i]}
				((LOADED)) || cnt="…"
			fi
			case $style in
			counts) label=" ${no} ${full[$i]}${cnt:+ $cnt} " ;;
			abbr) label=" ${no} ${abbr[$i]}${cnt:+ $cnt} " ;;
			numbered) label=" ${no} ${abbr[$i]} " ;;
			bare) label=" ${abbr[$i]} " ;;
			*) if ((i == SHEET)); then label=" ${no} ${abbr[$i]} "; else label=" ${no} "; fi ;;
			esac
			TBP+="$label"
			if ((i == SHEET)); then
				TB+="${TABBG}${TABFG}${B}${label}${R}"
			elif [[ $style == bare ]]; then
				TB+="${DI}${label}${R}"
			else
				TB+=" ${A}${no}${R}${DI}${label:3}${R}"
			fi
			TAB_HITS+=("$((x + 1)):$((x + ${#label})):$i")
			x=$((x + ${#label}))
			if ((i < SHEETS - 1)); then
				TB+=" "
				TBP+=" "
				x=$((x + 1))
			fi
		done
		((${#TBP} <= COLS - 14)) && return 0
	done
	return 0
}

range_tail() { # vis -> RT / RTP, the " first-last / count " counter
	local first=0 last=0
	if ((COUNT > 0)); then
		first=$((OFF + 1))
		last=$((OFF + $1))
		((last > COUNT)) && last=$COUNT
	fi
	RTP=" ${first}-${last} / ${COUNT} "
	RT="${DI}${RTP}${R}"
}

# Footer key legend: the sheet's own keys, as many as fit, leave keys last.
keys_fit() { # width -> KEYS / KEYSP
	local cols=$1 sep="  " ent="⏎" n i k a
	((cols >= 108)) && sep="   " ent="Enter"
	local -a kk=("↑↓|move" "$ent|$PRIM")
	case $SHEET in
	0) kk+=("t|start/stop" "L|logs" "d|remove" "Space|mark" "x|clear logs" "i|run") ;;
	1) kk+=("i|pull" "d|remove" "c|prune" "Space|mark" "H|history") ;;
	2 | 3) kk+=("i|create" "d|remove" "c|prune" "Space|mark") ;;
	4) kk+=("t|up/stop" "L|logs" "d|down") ;;
	5) kk+=("x|clear logs" "v|info" "S|stats") ;;
	esac
	kk+=("/|find" "?|help" "←→|sheet" "r|refresh")
	host_keys
	n=${#kk[@]}
	while :; do
		KEYS="" KEYSP=""
		for ((i = 0; i < n; i++)); do
			k=${kk[$i]%%|*}
			a=${kk[$i]#*|}
			KEYS+="${B}${k}${R}${DI} ${a}${sep}${R}"
			KEYSP+="${k} ${a}${sep}"
		done
		KEYS="  ${KEYS}${HK}"
		KEYSP="  ${KEYSP}${HKP}"
		((${#KEYSP} <= cols - 1 || n == 0)) && break
		n=$((n - 1))
	done
}

# Status text for the footer: spinner while busy, else the toast, else legend.
status_text() { # width -> ST_C / ST_P
	local w=$1 t=$TOAST max
	max=$((w - 6))
	((max < 4)) && max=4
	((${#t} > max)) && t="${t:0:$((max - 1))}…"
	if bg_busy; then
		local m=${t:-$BUSY_MSG}
		((${#m} > max)) && m="${m:0:$((max - 1))}…"
		if [[ -n $t ]]; then
			ST_C="  ${YE}${SPIN}${R} ${TOASTC}${m}${R}"
		else
			ST_C="  ${YE}${SPIN} ${m}${R}"
		fi
		ST_P="  ${SPIN} ${m}"
	elif [[ -n $t ]]; then
		ST_C="  ${TOASTC}${t}${R}"
		ST_P="  ${t}"
	elif ((NMARK > 0)); then
		ST_C="  ${A}✔${R} ${B}${TX}${NMARK} marked${R}${DI}  ·  ${R}${B}Space${R}${DI} toggle  ${R}${B}a${R}${DI} all/none  ${R}${B}d${R}${DI} remove all${R}"
		ST_P="  ✔ ${NMARK} marked  ·  Space toggle  a all/none  d remove all"
	else
		case $SHEET in
		0)
			ST_C="  ${GR}●${R}${DI} running  ${R}${YE}●${R}${DI} paused  ${R}${DI}○ stopped${R}"
			ST_P="  ● running  ● paused  ○ stopped"
			;;
		1)
			ST_C="  ${GR}●${R}${DI} in use  ${R}${YE}●${R}${DI} dangling  ${R}${DI}○ unused${R}"
			ST_P="  ● in use  ● dangling  ○ unused"
			;;
		4)
			ST_C="  ${GR}●${R}${DI} running  ${R}${YE}●${R}${DI} partial  ${R}${DI}○ stopped${R}"
			ST_P="  ● running  ● partial  ○ stopped"
			;;
		5)
			ST_C="  ${YE}●${R}${DI} reclaimable  ${R}${DI}○ nothing to reclaim${R}"
			ST_P="  ● reclaimable  ○ nothing to reclaim"
			;;
		*)
			ST_C="  ${GR}●${R}${DI} in use  ${R}${DI}○ unused${R}"
			ST_P="  ● in use  ○ unused"
			;;
		esac
		if ((w >= 106)); then
			ST_C+="${DI}  ·  click a row to select, click again for Enter${R}"
			ST_P+="  ·  click a row to select, click again for Enter"
		fi
	fi
}

header_right2() { # -> H2 / H2P: engine version and context
	case $ENGINE in
	ok)
		H2P="engine ${ENGINE_VER}  ·  ${CTX}"
		H2="${DI}${H2P}${R}"
		;;
	pending)
		H2P="engine …  ·  ${CTX}"
		H2="${DI}${H2P}${R}"
		;;
	missing)
		H2P="docker not found"
		H2="${RE}${H2P}${R}"
		;;
	*)
		H2P="engine offline  ·  ${CTX}"
		H2="${RE}engine offline${R}${DI}  ·  ${CTX}${R}"
		;;
	esac
}

render_compact() {
	get_size
	local cols=$COLS rows=$ROWS
	L=()
	if ((cols < 40 || rows < 8)); then
		small_notice "compact mode needs 40×8 (now ${cols}×${rows})."
		while ((${#L[@]} < rows)); do L+=(""); done
		draw_frame
		return
	fi
	local _r _s
	spread_to _s "  ${TITLEG}${R}  ${DI}${TOOLBOX_VERSION}${R}" "  DOCKER MANAGER  ${TOOLBOX_VERSION}" \
		"${DI}${OS_NAME}${R}" "${OS_NAME}" "$cols"
	L+=("$_s")
	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")

	TAB_Y=3
	local vis=$((rows - 6))
	((vis < 1)) && vis=1
	((SEL < OFF)) && OFF=$SEL
	((SEL >= OFF + vis)) && OFF=$((SEL - vis + 1))
	((OFF < 0)) && OFF=0
	if ((SEARCHING)); then
		TAB_HITS=()
		search_bar "$cols"
		L+=("$S_BAR")
	else
		build_tabs
		range_tail "$vis"
		spread_to _s "$TB" "$TBP" "$RT" "$RTP" "$cols"
		L+=("$_s")
	fi
	L+=("${RU}${_r}${R}")

	LIST_TOP=5
	LIST_BOTTOM=$((rows - 2))
	SHOW_AUX=0
	NAMEW=$((cols - 16))
	if ((cols >= 76)); then
		SHOW_AUX=1
		NAMEW=$((cols - 24))
	fi
	((NAMEW < 8)) && NAMEW=8
	local k fi msg
	for ((k = 0; k < vis; k++)); do
		fi=$((OFF + k))
		if ((fi < COUNT)); then
			list_row "$fi"
			L+=("$LR")
		elif ((k == 0)); then
			# No detail pane here: the empty state is the list's first line.
			case $ENGINE in
			ok) if [[ -n $QUERY ]]; then msg="nothing matches “${QUERY}” — Esc clears"; else msg="nothing here"; fi ;;
			pending) msg="reading Docker state…" ;;
			missing) msg="docker CLI not found on PATH" ;;
			*) msg="engine offline — start Docker, then press r" ;;
			esac
			clip_to msg "  ${DI}${msg}${R}" $((cols - 1))
			L+=("$msg")
		else
			L+=("")
		fi
	done

	L+=("${RU}${_r}${R}")
	local keys kp rinf="" rinfp=""
	prim_label
	if bg_busy || [[ -n $TOAST && $TOAST != "$TOAST_ACK" ]]; then
		# Compact has no status line: busy work and fresh toasts take the key row.
		status_text "$cols"
		keys=$ST_C kp=$ST_P
	else
		keys_fit $((cols - 12))
		keys=$KEYS kp=$KEYSP
	fi
	if ((cols - ${#kp} >= 14)); then
		rinfp="${COUNT} shown"
		rinf="${DI}${rinfp}${R}"
		if ((NMARK > 0)); then
			rinfp="✔ ${NMARK} marked"
			rinf="${A}✔${R} ${B}${TX}${NMARK} marked${R}"
		fi
	fi
	spread_to _s "$keys" "$kp" "$rinf" "$rinfp" "$cols"
	L+=("$_s")
	while ((${#L[@]} < rows)); do L+=(""); done
	draw_frame
}

render() {
	get_size
	local cols=$COLS rows=$ROWS
	L=()
	local compact=0
	[[ $DENSITY == compact ]] && compact=1
	[[ $DENSITY == auto ]] && ((cols < 64 || rows < 16)) && compact=1
	if ((compact)); then
		render_compact
		return
	fi
	if ((cols < 64 || rows < 16)); then
		small_notice "this UI needs at least 64×16 (now ${cols}×${rows})."
		while ((${#L[@]} < rows)); do L+=(""); done
		draw_frame
		return
	fi

	local lw=$((cols * 46 / 100))
	((lw < 36)) && lw=36
	((lw > cols - 26)) && lw=$((cols - 26))
	local rw=$((cols - lw - 1))
	SHOW_AUX=0
	NAMEW=$((lw - 15))
	if ((lw >= 46)); then
		SHOW_AUX=1
		NAMEW=$((lw - 23))
	fi
	((NAMEW < 10)) && NAMEW=10
	DET_W=$((rw - 1))

	# 1 header
	local _r _s
	dwg_tag
	spread_to _s "  ${TITLEG}${R}  ${DI}${TOOLBOX_VERSION}${R}" "  DOCKER MANAGER  ${TOOLBOX_VERSION}" \
		"${DW}${DI}${OS_NAME}${R} ${RU}·${R} ${DI}${SHELL_NAME}${R}" "${DWP}${OS_NAME} · ${SHELL_NAME}" "$cols"
	L+=("$_s")
	local sub="containers, images, volumes, networks, compose"
	header_right2
	# Not enough room for "engine … · context": keep the engine part alone.
	if ((${#sub} + 5 + ${#H2P} > cols)) && [[ $ENGINE == ok ]]; then
		H2P="engine ${ENGINE_VER}"
		H2="${DI}${H2P}${R}"
	fi
	spread_to _s "  ${DI}${sub}${R}" "  ${sub}" "$H2" "$H2P" "$cols"
	L+=("$_s")
	rule_to _r "$cols"
	L+=("${RU}${_r}${R}")

	# 2 sheet tabs
	local content_end=$((rows - 3))
	TAB_Y=4
	LIST_TOP=6
	LIST_BOTTOM=$content_end
	local vis=$((content_end - 6 + 1))
	((vis < 1)) && vis=1
	((SEL < OFF)) && OFF=$SEL
	((SEL >= OFF + vis)) && OFF=$((SEL - vis + 1))
	((OFF < 0)) && OFF=0
	if ((SEARCHING)); then
		TAB_HITS=()
		search_bar "$cols"
		L+=("$S_BAR")
	else
		build_tabs
		range_tail "$vis"
		spread_to _s "$TB" "$TBP" "$RT" "$RTP" "$cols"
		L+=("$_s")
	fi
	joint_rule_to _r "$cols" "$lw" "┬"
	L+=("${RU}${_r}${R}")

	# 3 content
	build_details "$vis"
	local k fi right
	for ((k = 0; k < vis; k++)); do
		fi=$((OFF + k))
		if ((fi < COUNT)); then
			list_row "$fi"
		else
			spaces_to LR "$lw"
		fi
		right="${DL[$k]:-}"
		((${#right} > DET_W)) && clip_to right "$right" "$DET_W"
		L+=("${LR}${RU}│${R}${right}")
	done

	# 4 footer
	joint_rule_to _r "$cols" "$lw" "┴"
	L+=("${RU}${_r}${R}")
	prim_label
	keys_fit "$cols"
	L+=("$KEYS")
	status_text "$cols"
	sheet_tag $((SHEET + 1)) "$SHEETS"
	local rinf="${DI}${COUNT} shown  ·  ${NRUN} running${R}  ${RU}│${R}  ${SH}"
	local rinfp="${COUNT} shown  ·  ${NRUN} running  │  ${SHP}"
	if ((cols - ${#ST_P} - ${#rinfp} < 4)); then
		rinf="${DI}${COUNT} shown  ·  ${NRUN} running${R}"
		rinfp="${COUNT} shown  ·  ${NRUN} running"
	fi
	if ((cols - ${#ST_P} - ${#rinfp} < 4)); then
		rinf=""
		rinfp=""
	fi
	spread_to _s "$ST_C" "$ST_P" "$rinf" "$rinfp" "$cols"
	L+=("$_s")

	while ((${#L[@]} < rows)); do L+=(""); done
	draw_frame
}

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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh everything"
		""
		"${A}containers${R}     ${B}t${R} start/stop ${DI}·${R} ${B}R${R} restart ${DI}·${R} ${B}p${R} pause"
		"               ${B}e${R} shell ${DI}·${R} ${B}L${R} logs ${DI}·${R} ${B}K${R} kill ${DI}·${R} ${B}d${R} remove"
		"               ${B}x${R} clear logs ${DI}·${R} ${B}i${R} run a new container"
		"${A}images${R}         ${B}Enter${R} run ${DI}·${R} ${B}i${R} pull ${DI}·${R} ${B}d${R} remove"
		"               ${B}H${R} layer history"
		"${A}volumes${R}        ${B}i${R} create ${DI}·${R} ${B}d${R} remove"
		"${A}networks${R}       ${B}i${R} create ${DI}·${R} ${B}d${R} remove"
		"${A}compose${R}        ${B}t${R} up/stop ${DI}·${R} ${B}R${R} restart ${DI}·${R} ${B}L${R} logs"
		"               ${B}p${R} pull ${DI}·${R} ${B}v${R} config ${DI}·${R} ${B}d${R} down"
		"${A}system${R}         ${B}Enter${R} prune the row ${DI}·${R} ${B}x${R} clear all logs"
		"${A}any sheet${R}      ${B}v${R} inspect ${DI}·${R} ${B}c${R} prune ${DI}·${R} ${B}S${R} live stats"
		"               ${B}X${R} switch docker context"
		"${A}bulk${R}           ${B}Space${R} mark ${DI}·${R} ${B}a${R} all/none ${DI}·${R} ${B}Esc${R} clear marks"
		"               ${B}d t R K x${R} act on every marked row"
		"${A}prune${R}          asks for a minimum age (12h, 7d) first"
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

# --- Leaving the TUI for plain output (DESIGN.md §6) ------------------------
# Shells, logs, prompts and anything destructive run on the normal screen as
# a child process; the UI comes back after Enter and refreshes. Ctrl-C ends
# the child (logs -f, stats), never this tool.
on_signal() {
	bg_cleanup
	restore_term
	exit 130
}

term_open() { # title
	bg_stop
	JOB=""
	restore_term
	printf '\n\n  %s%s%s\n  %s%s%s\n\n' "$B" "$1" "$R" "$RU" \
		"──────────────────────────────────────────────" "$R"
	trap ':' INT
}

term_close() { # [toast] [color]
	printf '\n  %sPress Enter to return to Docker Manager…%s' "$DI" "$R"
	read -r _ || true
	trap on_signal INT
	init_term
	toast "${1:-}" "${2:-$MU}"
	start_scan
}

run_shown() { # cmd... : print the command, run it, report the exit code -> RC
	local shown
	case $1 in
	dk | dk_tty) shown="docker ${*:2}" ;;
	compose_in) shown="${COMPOSE_CMD:-docker compose} -p ${P_NAME[$2]} ${*:3}" ;;
	*) shown="$*" ;;
	esac
	printf '  %s$ %s%s\n\n' "$DI" "$shown" "$R"
	"$@"
	RC=$?
	printf '\n'
	if ((RC == 0)); then
		printf '  %s✔ done%s\n' "$GR" "$R"
	else
		printf '  %s✖ exited with code %s%s\n' "$RE" "$RC" "$R"
	fi
	return "$RC"
}

ask() { # var prompt [default] : one line from the user, default when empty
	local _ans
	if [[ -n ${3:-} ]]; then
		printf '%s%s[%s]%s ' "$2" "$DI" "$3" "$R"
	else
		printf '%s' "$2"
	fi
	IFS= read -r _ans || _ans=""
	[[ -z $_ans ]] && _ans=${3:-}
	printf -v "$1" '%s' "$_ans"
}

page() { # cmd... : long output through less when it exists
	if command -v less >/dev/null 2>&1; then
		"$@" 2>&1 | less -R
	else
		"$@" 2>&1
	fi
}

# Compose commands run from the project's own directory with its files, so a
# compose file in the caller's directory can never be picked up instead.
compose_in() { # project-index cmd... (compose args)
	local i=$1 dir f s
	shift
	local -a ca=(-p "${P_NAME[$i]}")
	dir=${P_WDIR[$i]//\\//}
	s=${P_CFG[$i]}
	while [[ -n $s ]]; do
		f=${s%%,*}
		if [[ $f == "$s" ]]; then s=""; else s=${s#*,}; fi
		f=${f//\\//}
		[[ -n $f && -f $f ]] && ca+=(-f "$f")
	done
	(
		cd -- "$dir" 2>/dev/null || cd -- "$SCRIPT_DIR" || exit 1
		dkc "${ca[@]}" "$@"
	)
}

# --- Actions ----------------------------------------------------------------
need_engine() { # 0 when the engine is usable, else a toast
	[[ $ENGINE == ok ]] && return 0
	case $ENGINE in
	pending) toast "still reading Docker state…" "$YE" ;;
	missing) toast "docker CLI not found — install Docker first" "$RE" ;;
	*) toast "engine offline — start Docker, then press r" "$RE" ;;
	esac
	return 1
}

not_here() { # key what
	toast "$1: $2" "$YE"
}

activate() { # Enter / o
	if [[ $ENGINE == down ]]; then
		start_engine
		return
	fi
	if [[ $ENGINE == missing ]]; then
		toast "docker CLI not found — see docs.docker.com/get-docker" "$RE"
		return
	fi
	need_engine || return
	if ! sel_gi; then
		case $SHEET in
		0 | 1 | 2 | 3) new_item ;;
		*) start_scan "refreshed" ;;
		esac
		return
	fi
	case $SHEET in
	0)
		case ${C_STATE[$GI]} in
		running) do_shell "$GI" ;;
		paused) quick "resuming ${C_NAME[$GI]}…" "${C_NAME[$GI]} resumed" dk unpause "${C_ID[$GI]}" ;;
		*) quick "starting ${C_NAME[$GI]}…" "${C_NAME[$GI]} started" dk start "${C_ID[$GI]}" ;;
		esac
		;;
	1) do_run "${I_REPO[$GI]}:${I_TAG[$GI]}" ;;
	2 | 3) do_inspect ;;
	4)
		if ((P_RUN[GI] > 0)); then do_logs; else compose_quick up; fi
		;;
	5) do_prune_row "$GI" ;;
	esac
}

toggle() { # t : start/stop a container, up/stop a compose project
	need_engine || return
	if ((SHEET == 0)) && marked_list; then
		bulk_toggle
		return
	fi
	sel_gi || return
	case $SHEET in
	0)
		local id=${C_ID[$GI]} nm=${C_NAME[$GI]}
		case ${C_STATE[$GI]} in
		running | restarting) quick "stopping $nm…" "$nm stopped" dk stop "$id" ;;
		paused) quick "stopping $nm…" "$nm stopped" stop_paused "$id" ;;
		*) quick "starting $nm…" "$nm started" dk start "$id" ;;
		esac
		;;
	4) if ((P_RUN[GI] > 0)); then compose_quick stop; else compose_quick up; fi ;;
	*) not_here t "start/stop works on containers and compose" ;;
	esac
}

# t with marks: stop the marked containers that are running; when none is
# running, start them all. One docker command, behind the spinner.
bulk_toggle() {
	action_busy && return
	local i
	local -a run=() rest=() paused=()
	for i in "${MG[@]}"; do
		case ${C_STATE[$i]} in
		running | restarting) run+=("${C_ID[$i]}") ;;
		paused) paused+=("${C_ID[$i]}") ;;
		*) rest+=("${C_ID[$i]}") ;;
		esac
	done
	if ((${#run[@]} + ${#paused[@]} > 0)); then
		if ((${#paused[@]})); then
			# Paused ones are resumed first, or stop would wait for them.
			quick "stopping $((${#run[@]} + ${#paused[@]})) containers…" \
				"$((${#run[@]} + ${#paused[@]})) containers stopped" \
				bulk_stop_paused ${paused[@]+"${paused[@]}"} -- ${run[@]+"${run[@]}"}
		else
			quick "stopping ${#run[@]} containers…" "${#run[@]} containers stopped" dk stop "${run[@]}"
		fi
	else
		quick "starting ${#rest[@]} containers…" "${#rest[@]} containers started" dk start "${rest[@]}"
	fi
	clear_marks
}

bulk_stop_paused() { # paused-ids... -- running-ids...
	local -a p=() r=()
	while (($#)) && [[ $1 != -- ]]; do
		p+=("$1")
		shift
	done
	shift
	r=("$@")
	dk unpause "${p[@]}" >/dev/null 2>&1
	dk stop "${p[@]}" ${r[@]+"${r[@]}"}
}

# d with marks: one confirmation, one docker command for every marked item.
bulk_remove() {
	local i what nm force=0 used=0
	local -a args=() names=()
	case $SHEET in
	0)
		what=containers
		for i in "${MG[@]}"; do
			names+=("${C_NAME[$i]}  ${C_STATE[$i]}")
			args+=("${C_ID[$i]}")
			case ${C_STATE[$i]} in exited | created | dead) ;; *) force=1 ;; esac
		done
		;;
	1)
		what=images
		for i in "${MG[@]}"; do
			item_key 1 "$i"
			names+=("$IK  ${I_SIZE[$i]}")
			args+=("$IK")
			((I_USED[i] > 0)) && used=1
		done
		;;
	2)
		what=volumes
		for i in "${MG[@]}"; do
			names+=("${V_NAME[$i]}  ${V_USERS[$i]:+(used by ${V_USERS[$i]})}")
			args+=("${V_NAME[$i]}")
		done
		;;
	3)
		what=networks
		for i in "${MG[@]}"; do
			case ${N_NAME[$i]} in bridge | host | none) continue ;; esac
			names+=("${N_NAME[$i]}")
			args+=("${N_NAME[$i]}")
		done
		;;
	esac
	if ((${#args[@]} == 0)); then
		toast "nothing removable is marked (built-in networks stay)" "$YE"
		return
	fi
	term_open "Remove ${#args[@]} $what"
	for nm in "${names[@]}"; do printf '    %s\n' "$nm"; done
	printf '\n'
	local -a cmd=()
	case $SHEET in
	0)
		cmd=(dk rm)
		if ((force)); then
			printf '  %sSome are running: they will be stopped and removed (force).%s\n' "$YE" "$R"
			cmd+=(-f)
		fi
		;;
	1) cmd=(dk rmi) ;;
	2)
		cmd=(dk volume rm)
		printf '  %sThe data in these volumes is deleted for good.%s\n' "$YE" "$R"
		;;
	3) cmd=(dk network rm) ;;
	esac
	if confirm_yes "  Remove all ${#args[@]}? [y/N] "; then
		((SHEET == 0)) && confirm_yes "  Also remove their anonymous volumes? [y/N] " && cmd+=(-v)
		((SHEET == 1 && used)) &&
			confirm_yes "  Some are used by containers. Force? [y/N] " && cmd+=(-f)
		printf '\n'
		clear_marks
		if run_shown "${cmd[@]}" "${args[@]}"; then
			term_close "${#args[@]} $what removed" "$GR"
		else
			term_close "some $what could not be removed — see the output" "$RE"
		fi
	else
		printf '  cancelled — nothing removed.\n'
		term_close "remove cancelled"
	fi
}

do_clear_logs() { # x : measure, confirm, empty container log files
	need_engine || return
	action_busy && return
	local -a ids=()
	local scope i
	case $SHEET in
	0)
		if marked_list; then
			for i in "${MG[@]}"; do ids+=("${C_FULL[$i]}"); done
			scope="${#ids[@]} marked containers"
		else
			sel_gi || return
			ids=("${C_FULL[$GI]}")
			scope=${C_NAME[$GI]}
		fi
		;;
	5)
		ids=(all)
		scope="all containers"
		;;
	*)
		not_here x "log cleanup works on containers and the system sheet"
		return
		;;
	esac
	term_open "Clear container logs — $scope"
	printf '  %sMeasuring with a short-lived %s container (pulled once if missing)…%s\n\n' "$DI" "$LOG_IMAGE" "$R"
	log_root
	local out rc line id kb total=0 n=0
	out=$(log_helper size "${ids[@]}" 2>&1)
	rc=$?
	if ((rc != 0)); then
		printf '%s\n\n  %s✖ could not read the log files (code %s).%s\n' "$out" "$RE" "$rc" "$R"
		printf '  %sThis needs a Linux engine whose data dir is %s.%s\n' "$DI" "$LOG_ROOT" "$R"
		term_close "could not read container logs" "$RE"
		return
	fi
	while read -r id kb; do
		[[ $kb =~ ^[0-9]+$ && ${#id} -ge 12 ]] || continue
		name_of "$id"
		kb_human "$kb"
		printf '    %8s  %s\n' "$KBH" "$NM"
		total=$((total + kb))
		n=$((n + 1))
	done <<<"$out"
	if ((n == 0 || total == 0)); then
		printf '  No log files to clear. (Drivers like none, syslog or journald keep no\n  files here; json-file and local do.)\n'
		term_close "no container logs to clear"
		return
	fi
	kb_human "$total"
	printf '\n  %s%s in %s container log(s).%s\n' "$B" "$KBH" "$n" "$R"
	printf '  The log history shown by docker logs is deleted; new output keeps being\n  logged. Containers keep running.\n\n'
	if confirm_yes "  Clear these logs? [y/N] "; then
		out=$(log_helper clear "${ids[@]}" 2>&1)
		rc=$?
		clear_marks
		if ((rc == 0)); then
			printf '  %s✔ %s freed%s\n' "$GR" "$KBH" "$R"
			term_close "container logs cleared — $KBH freed" "$GR"
		else
			printf '%s\n  %s✖ clearing failed (code %s)%s\n' "$out" "$RE" "$rc" "$R"
			term_close "clearing logs failed" "$RE"
		fi
	else
		printf '  cancelled — nothing cleared.\n'
		term_close "log cleanup cancelled"
	fi
}

do_history() { # H : an image's layers
	need_engine || return
	((SHEET == 1)) || {
		not_here H "history works on images"
		return
	}
	sel_gi || return
	action_busy && return
	item_key 1 "$GI"
	term_open "History — $IK"
	if command -v less >/dev/null 2>&1; then
		dk history --no-trunc --format 'table {{.CreatedSince}}\t{{.Size}}\t{{.CreatedBy}}' "${I_ID[$GI]}" 2>&1 | less -RS
	else
		dk history --format 'table {{.CreatedSince}}\t{{.Size}}\t{{.CreatedBy}}' "${I_ID[$GI]}" 2>&1
	fi
	term_close
}

# Prune age filter: Docker's `until` takes Go durations (h, m), so days are
# converted. An answer that is not understood cancels — a typo must never
# widen a deletion to "any age".
AGE=""
ask_age() { # -> AGE ("" = any age, e.g. "168h"); 1 when the answer is unusable
	local a n
	ask a "  Only items older than (e.g. 12h, 7d; empty = any age) "
	AGE=""
	[[ -z $a ]] && return 0
	if [[ $a =~ ^([0-9]+)([dhm])$ ]]; then
		n=$((10#${BASH_REMATCH[1]}))
		case ${BASH_REMATCH[2]} in
		d) AGE="$((n * 24))h" ;;
		h) AGE="${n}h" ;;
		m) AGE="${n}m" ;;
		esac
		return 0
	fi
	printf '  %s"%s" is not an age like 12h or 7d — cancelled, nothing removed.%s\n' "$YE" "$a" "$R"
	return 1
}

compose_quick() { # up | stop | restart
	[[ -n $COMPOSE_CMD ]] || {
		toast "docker compose not found — install the compose plugin" "$RE"
		return
	}
	local nm=${P_NAME[$GI]}
	case $1 in
	up) quick "starting $nm…" "$nm is up" compose_in "$GI" up -d ;;
	stop) quick "stopping $nm…" "$nm stopped" compose_in "$GI" stop ;;
	restart) quick "restarting $nm…" "$nm restarted" compose_in "$GI" restart ;;
	esac
}

restart() { # R
	need_engine || return
	if ((SHEET == 0)) && marked_list; then
		action_busy && return
		local -a ids=()
		local i
		for i in "${MG[@]}"; do ids+=("${C_ID[$i]}"); done
		quick "restarting ${#ids[@]} containers…" "${#ids[@]} containers restarted" dk restart "${ids[@]}"
		clear_marks
		build_list
		return
	fi
	sel_gi || return
	case $SHEET in
	0) quick "restarting ${C_NAME[$GI]}…" "${C_NAME[$GI]} restarted" dk restart "${C_ID[$GI]}" ;;
	4) compose_quick restart ;;
	*) not_here R "restart works on containers and compose" ;;
	esac
}

pause_key() { # p : pause/resume a container, pull a compose project
	need_engine || return
	sel_gi || return
	case $SHEET in
	0)
		case ${C_STATE[$GI]} in
		paused) quick "resuming ${C_NAME[$GI]}…" "${C_NAME[$GI]} resumed" dk unpause "${C_ID[$GI]}" ;;
		running) quick "pausing ${C_NAME[$GI]}…" "${C_NAME[$GI]} paused" dk pause "${C_ID[$GI]}" ;;
		*) toast "${C_NAME[$GI]} is not running" "$YE" ;;
		esac
		;;
	4)
		[[ -n $COMPOSE_CMD ]] || {
			toast "docker compose not found" "$RE"
			return
		}
		action_busy && return
		term_open "Pull images — ${P_NAME[$GI]}"
		run_shown compose_in "$GI" pull
		term_close "pulled ${P_NAME[$GI]}" "$GR"
		;;
	*) not_here p "pause works on containers, pull on compose" ;;
	esac
}

do_shell() { # container index
	local i=$1
	[[ ${C_STATE[$i]} == running ]] || {
		toast "${C_NAME[$i]} is not running — press t to start it" "$YE"
		return
	}
	action_busy && return
	term_open "Shell — ${C_NAME[$i]}"
	printf '  %sbash when the image has it, else sh · exit to return%s\n\n' "$DI" "$R"
	dk_tty exec -it "${C_ID[$i]}" sh -c 'if command -v bash >/dev/null 2>&1; then exec bash; else exec sh; fi'
	term_close "left ${C_NAME[$i]}"
}

do_logs() { # L
	need_engine || return
	sel_gi || return
	action_busy && return
	case $SHEET in
	0)
		term_open "Logs — ${C_NAME[$GI]}"
		printf '  %slast 200 lines, following · Ctrl-C to stop%s\n\n' "$DI" "$R"
		dk logs -f --tail 200 "${C_ID[$GI]}"
		term_close
		;;
	4)
		[[ -n $COMPOSE_CMD ]] || {
			toast "docker compose not found" "$RE"
			return
		}
		term_open "Logs — ${P_NAME[$GI]}"
		printf '  %slast 100 lines per service, following · Ctrl-C to stop%s\n\n' "$DI" "$R"
		compose_in "$GI" logs -f --tail 100
		term_close
		;;
	*) not_here L "logs work on containers and compose" ;;
	esac
}

do_inspect() { # v
	need_engine || return
	action_busy && return
	if ((SHEET == 5)); then
		term_open "Engine info"
		page dk info
		term_close
		return
	fi
	sel_gi || return
	case $SHEET in
	0)
		term_open "Inspect — ${C_NAME[$GI]}"
		page dk inspect "${C_ID[$GI]}"
		;;
	1)
		term_open "Inspect — ${I_REPO[$GI]}:${I_TAG[$GI]}"
		page dk image inspect "${I_ID[$GI]}"
		;;
	2)
		term_open "Inspect — ${V_NAME[$GI]}"
		page dk volume inspect "${V_NAME[$GI]}"
		;;
	3)
		term_open "Inspect — ${N_NAME[$GI]}"
		page dk network inspect "${N_NAME[$GI]}"
		;;
	4)
		[[ -n $COMPOSE_CMD ]] || {
			toast "docker compose not found" "$RE"
			return
		}
		term_open "Config — ${P_NAME[$GI]}"
		page compose_in "$GI" config
		;;
	esac
	term_close
}

do_stats() { # S
	need_engine || return
	action_busy && return
	term_open "Live stats"
	printf '  %sall running containers · Ctrl-C to stop%s\n\n' "$DI" "$R"
	dk stats
	term_close
}

do_run() { # [image] : docker run with prompts
	need_engine || return
	action_busy && return
	local img name ports envs extra cmd mode p
	term_open "Run a container"
	printf '  %sLeave a field empty to skip it. Lists are separated by spaces.%s\n\n' "$DI" "$R"
	ask img "  image     " "${1:-}"
	if [[ -z $img ]]; then
		printf '\n  cancelled — no image given.\n'
		term_close "run cancelled"
		return
	fi
	ask name "  name      "
	ask ports "  ports     (host:container, e.g. 8080:80) "
	ask envs "  env       (KEY=value) "
	ask extra "  options   (more docker run flags, e.g. -v data:/data) "
	ask cmd "  command   "
	ask mode "  detached (d) or interactive, removed on exit (i)? " d
	local -a args=(run) xs=()
	if [[ $mode == [iI]* ]]; then args+=(-it --rm); else args+=(-d); fi
	[[ -n $name ]] && args+=(--name "$name")
	for p in ${ports//,/ }; do args+=(-p "$p"); done
	for p in $envs; do args+=(-e "$p"); done
	if [[ -n $extra ]]; then
		read -ra xs <<<"$extra"
		args+=("${xs[@]}")
	fi
	args+=("$img")
	if [[ -n $cmd ]]; then
		read -ra xs <<<"$cmd"
		args+=("${xs[@]}")
	fi
	printf '\n'
	if [[ $mode == [iI]* ]]; then run_shown dk_tty "${args[@]}"; else run_shown dk "${args[@]}"; fi
	if ((RC == 0)); then term_close "container from $img started" "$GR"; else term_close "docker run failed (code $RC)" "$RE"; fi
}

do_pull() { # [default ref]
	local ref
	term_open "Pull an image"
	ask ref "  image (name[:tag]) " "${1:-}"
	if [[ -z $ref ]]; then
		printf '\n  cancelled.\n'
		term_close "pull cancelled"
		return
	fi
	printf '\n'
	if run_shown dk pull "$ref"; then term_close "pulled $ref" "$GR"; else term_close "pull of $ref failed" "$RE"; fi
}

new_item() { # i
	need_engine || return
	action_busy && return
	local name drv
	case $SHEET in
	0) do_run ;;
	1)
		if sel_gi && [[ ${I_REPO[$GI]} != "<none>" ]]; then
			do_pull "${I_REPO[$GI]}:${I_TAG[$GI]}"
		else
			do_pull
		fi
		;;
	2)
		term_open "Create a volume"
		ask name "  name    (empty = generated) "
		ask drv "  driver  " local
		printf '\n'
		if [[ -n $name ]]; then
			run_shown dk volume create --driver "$drv" "$name"
		else
			run_shown dk volume create --driver "$drv"
		fi
		if ((RC == 0)); then term_close "volume created" "$GR"; else term_close "volume create failed" "$RE"; fi
		;;
	3)
		term_open "Create a network"
		ask name "  name    "
		if [[ -z $name ]]; then
			printf '\n  cancelled — a network needs a name.\n'
			term_close "create cancelled"
			return
		fi
		ask drv "  driver  " bridge
		printf '\n'
		if run_shown dk network create --driver "$drv" "$name"; then
			term_close "network $name created" "$GR"
		else
			term_close "network create failed" "$RE"
		fi
		;;
	*) not_here i "new works on containers, images, volumes, networks" ;;
	esac
}

do_remove() { # d : remove the selection (compose: down), always confirmed
	need_engine || return
	action_busy && return
	if ((SHEET <= 3)) && marked_list; then
		bulk_remove
		return
	fi
	sel_gi || return
	local -a args=()
	case $SHEET in
	0)
		local nm=${C_NAME[$GI]}
		term_open "Remove container — $nm"
		printf '  image   : %s\n  state   : %s\n\n' "${C_IMAGE[$GI]}" "${C_STATUS[$GI]}"
		args=(rm)
		[[ ${C_STATE[$GI]} != exited && ${C_STATE[$GI]} != created && ${C_STATE[$GI]} != dead ]] && {
			printf '  %sIt is %s: it will be stopped and removed (force).%s\n' "$YE" "${C_STATE[$GI]}" "$R"
			args+=(-f)
		}
		if confirm_yes "  Remove $nm? [y/N] "; then
			confirm_yes "  Also remove its anonymous volumes? [y/N] " && args+=(-v)
			printf '\n'
			if run_shown dk "${args[@]}" "${C_ID[$GI]}"; then term_close "$nm removed" "$GR"; else term_close "remove failed" "$RE"; fi
		else
			printf '  cancelled — nothing removed.\n'
			term_close "remove cancelled"
		fi
		;;
	1)
		local ref="${I_REPO[$GI]}:${I_TAG[$GI]}"
		[[ ${I_REPO[$GI]} == "<none>" ]] && ref=${I_ID[$GI]}
		term_open "Remove image — $ref"
		printf '  size    : %s\n  used by : %s\n\n' "${I_SIZE[$GI]}" "${I_USERS[$GI]:-no containers}"
		args=(rmi)
		if confirm_yes "  Remove $ref? [y/N] "; then
			if ((I_USED[GI] > 0)); then
				confirm_yes "  Containers use it. Force (they keep running on the old layers)? [y/N] " && args+=(-f)
			fi
			printf '\n'
			if run_shown dk "${args[@]}" "$ref"; then term_close "$ref removed" "$GR"; else term_close "remove failed" "$RE"; fi
		else
			printf '  cancelled — nothing removed.\n'
			term_close "remove cancelled"
		fi
		;;
	2)
		local nm=${V_NAME[$GI]}
		term_open "Remove volume — $nm"
		printf '  used by : %s\n\n' "${V_USERS[$GI]:-no containers}"
		printf '  %sThe data in this volume is deleted for good.%s\n\n' "$YE" "$R"
		if confirm_yes "  Remove volume $nm? [y/N] "; then
			printf '\n'
			if run_shown dk volume rm "$nm"; then term_close "volume removed" "$GR"; else term_close "remove failed" "$RE"; fi
		else
			printf '  cancelled — nothing removed.\n'
			term_close "remove cancelled"
		fi
		;;
	3)
		local nm=${N_NAME[$GI]}
		case $nm in bridge | host | none)
			toast "$nm is a built-in network and cannot be removed" "$YE"
			return
			;;
		esac
		term_open "Remove network — $nm"
		printf '  members : %s\n\n' "${N_USERS[$GI]:-none}"
		if confirm_yes "  Remove network $nm? [y/N] "; then
			printf '\n'
			if run_shown dk network rm "$nm"; then term_close "network $nm removed" "$GR"; else term_close "remove failed" "$RE"; fi
		else
			printf '  cancelled — nothing removed.\n'
			term_close "remove cancelled"
		fi
		;;
	4)
		[[ -n $COMPOSE_CMD ]] || {
			toast "docker compose not found" "$RE"
			return
		}
		local nm=${P_NAME[$GI]}
		term_open "Compose down — $nm"
		printf '  Stops and removes the project'"'"'s containers and networks.\n\n'
		args=(down)
		if confirm_yes "  Take $nm down? [y/N] "; then
			confirm_yes "  Also delete its named volumes (data)? [y/N] " && args+=(-v)
			printf '\n'
			if run_shown compose_in "$GI" "${args[@]}"; then term_close "$nm is down" "$GR"; else term_close "down failed" "$RE"; fi
		else
			printf '  cancelled — nothing changed.\n'
			term_close "down cancelled"
		fi
		;;
	*) not_here d "remove works on containers, images, volumes, networks, compose" ;;
	esac
}

do_kill() { # K
	need_engine || return
	((SHEET == 0)) || {
		not_here K "kill works on containers"
		return
	}
	if marked_list; then
		bulk_kill
		return
	fi
	sel_gi || return
	[[ ${C_STATE[$GI]} == running || ${C_STATE[$GI]} == paused ]] || {
		toast "${C_NAME[$GI]} is not running" "$YE"
		return
	}
	action_busy && return
	term_open "Kill — ${C_NAME[$GI]}"
	printf '  Sends SIGKILL: the process gets no chance to shut down cleanly.\n\n'
	if confirm_yes "  Kill ${C_NAME[$GI]}? [y/N] "; then
		printf '\n'
		if run_shown dk kill "${C_ID[$GI]}"; then term_close "${C_NAME[$GI]} killed" "$GR"; else term_close "kill failed" "$RE"; fi
	else
		printf '  cancelled.\n'
		term_close "kill cancelled"
	fi
}

bulk_kill() { # K with marks: SIGKILL every marked running/paused container
	action_busy && return
	local i
	local -a ids=() names=()
	for i in "${MG[@]}"; do
		case ${C_STATE[$i]} in running | paused | restarting) ;; *) continue ;; esac
		ids+=("${C_ID[$i]}")
		names+=("${C_NAME[$i]}")
	done
	if ((${#ids[@]} == 0)); then
		toast "none of the marked containers is running" "$YE"
		return
	fi
	term_open "Kill ${#ids[@]} containers"
	for i in "${names[@]}"; do printf '    %s
' "$i"; done
	printf '
  Sends SIGKILL: the processes get no chance to shut down cleanly.

'
	if confirm_yes "  Kill all ${#ids[@]}? [y/N] "; then
		printf '
'
		clear_marks
		if run_shown dk kill "${ids[@]}"; then term_close "${#ids[@]} containers killed" "$GR"; else term_close "kill failed" "$RE"; fi
	else
		printf '  cancelled.
'
		term_close "kill cancelled"
	fi
}

prune_run() { # title explanation all-question all-flag age(1/0) cmd...
	local title=$1 why=$2 q=$3 flag=$4 age=$5
	shift 5
	term_open "$title"
	printf '  %s\n\n' "$why"
	local -a args=("$@")
	if [[ -n $q ]]; then
		confirm_yes "  $q [y/N] " && args+=("$flag")
	fi
	if ((age)); then
		if ! ask_age; then
			term_close "prune cancelled"
			return
		fi
		[[ -n $AGE ]] && args+=(--filter "until=$AGE")
	fi
	if confirm_yes "  Prune now? [y/N] "; then
		printf '\n'
		if run_shown "${args[@]}" -f; then term_close "pruned" "$GR"; else term_close "prune failed" "$RE"; fi
	else
		printf '  cancelled — nothing removed.\n'
		term_close "prune cancelled"
	fi
}

# Volume prune has no age filter in Docker (only labels), so it never asks.
prune_kind() { # containers | images | volumes | networks | build
	case $1 in
	containers) prune_run "Prune containers" "Removes stopped containers." "" "" 1 dk container prune ;;
	images) prune_run "Prune images" "Removes dangling (untagged) images." \
		"Also remove every image no container uses?" -a 1 dk image prune ;;
	volumes) prune_run "Prune volumes" "Removes unused anonymous volumes." \
		"Also remove unused NAMED volumes (their data is lost)?" -a 0 dk volume prune ;;
	networks) prune_run "Prune networks" "Removes networks no container uses." "" "" 1 dk network prune ;;
	build) prune_run "Prune build cache" "Removes dangling build cache." \
		"Remove ALL build cache, not only dangling?" -a 1 dk builder prune ;;
	esac
}

do_prune() { # c : prune what this sheet lists
	need_engine || return
	action_busy && return
	case $SHEET in
	0) prune_kind containers ;;
	1) prune_kind images ;;
	2) prune_kind volumes ;;
	3) prune_kind networks ;;
	4) not_here c "nothing to prune here — d takes a project down" ;;
	5) sel_gi && do_prune_row "$GI" ;;
	esac
}

do_prune_row() { # system row index: df types, then logs, then everything
	local i=$1 n=${#D_TYPE[@]}
	if ((i == n)); then
		do_clear_logs
		return
	fi
	case ${D_TYPE[$i]:-all} in
	Images) prune_kind images ;;
	Containers) prune_kind containers ;;
	"Local Volumes") prune_kind volumes ;;
	"Build Cache") prune_kind build ;;
	*)
		term_open "System prune"
		printf '  Removes stopped containers, unused networks, dangling images and\n  dangling build cache.\n\n'
		local -a args=(system prune)
		confirm_yes "  Also remove every unused image (not only dangling)? [y/N] " && args+=(-a)
		if confirm_yes "  Also remove unused volumes (their data is lost)? [y/N] "; then
			args+=(--volumes)
			# Docker rejects `until` together with --volumes.
			printf '  %s(no age filter: Docker does not allow one together with volumes)%s\n' "$DI" "$R"
		else
			if ! ask_age; then
				term_close "prune cancelled"
				return
			fi
			[[ -n $AGE ]] && args+=(--filter "until=$AGE")
		fi
		if confirm_yes "  Prune now? [y/N] "; then
			printf '\n'
			if run_shown dk "${args[@]}" -f; then term_close "system pruned" "$GR"; else term_close "prune failed" "$RE"; fi
		else
			printf '  cancelled — nothing removed.\n'
			term_close "prune cancelled"
		fi
		;;
	esac
}

do_context() { # X
	command -v docker >/dev/null 2>&1 || {
		toast "docker CLI not found" "$RE"
		return
	}
	action_busy && return
	local name
	term_open "Docker context"
	dk context ls
	printf '\n'
	ask name "  switch to (empty = keep ${CTX}) "
	if [[ -z $name || $name == "$CTX" ]]; then
		printf '\n  unchanged.\n'
		term_close "context unchanged"
		return
	fi
	printf '\n'
	if run_shown dk context use "$name"; then
		docker_context
		ENGINE_VER="…" # the new context may be another engine: full rescan
		term_close "context: $CTX" "$GR"
	else
		term_close "context switch failed" "$RE"
	fi
}

start_engine() { # Enter while the engine is offline
	action_busy && return
	term_open "Start the Docker engine"
	if on_windows || [[ $OS_NAME == macOS ]]; then
		run_shown dk desktop start ||
			printf '\n  %sStart Docker Desktop from the Start menu / Applications instead.%s\n' "$DI" "$R"
	else
		printf '  On Linux the engine is a system service. Start it with:\n\n'
		printf '    sudo systemctl start docker\n\n'
		printf '  (or start Docker Desktop if you use it).\n'
	fi
	term_close
}

handle_mouse() {
	((SETTINGS)) && return
	local b x y act s="$1" h hs rest he hm
	act="${s: -1}"
	s="${s%?}"
	IFS=';' read -r b x y <<<"$s"
	[[ $b =~ ^[0-9]+$ ]] || return
	if ((b >= 64)); then
		if ((b == 64)); then move_sel -3; elif ((b == 65)); then move_sel 3; fi
		return
	fi
	((b & 32)) && return       # motion
	(((b & 3) != 0)) && return # left button only
	[[ $act == "M" ]] || return
	for h in ${TAB_HITS[@]+"${TAB_HITS[@]}"}; do
		hs=${h%%:*} rest=${h#*:}
		he=${rest%%:*} hm=${rest#*:}
		if ((y == TAB_Y && x >= hs && x <= he)); then
			set_sheet "$hm"
			return
		fi
	done
	if ((y >= LIST_TOP && y <= LIST_BOTTOM)); then
		local idx=$((OFF + y - LIST_TOP))
		if ((idx < COUNT)); then
			if ((idx == SEL)); then activate; else SEL=$idx; fi
		fi
	fi
}

handle_ev() {
	EV="${1:-$EV}"
	if ((SEARCHING)); then
		case "$EV" in
		ENTER) SEARCHING=0 ;;
		ESC | CTRLC)
			SEARCHING=0
			QUERY=""
			SEL=0
			OFF=0
			build_list
			;;
		BACKSPACE)
			QUERY="${QUERY%?}"
			SEL=0
			OFF=0
			build_list
			;;
		UP) move_sel -1 ;;
		DOWN) move_sel 1 ;;
		KEY:*)
			QUERY+="${EV#KEY:}"
			SEL=0
			OFF=0
			build_list
			;;
		esac
		return 0 # explicit: build_list's last test must not end the loop
	fi

	if ((SETTINGS)); then
		case "$EV" in
		UP | KEY:k) ((SET_ROW > 0)) && SET_ROW=$((SET_ROW - 1)) || SET_ROW=2 ;;
		DOWN | KEY:j) ((SET_ROW < 2)) && SET_ROW=$((SET_ROW + 1)) || SET_ROW=0 ;;
		LEFT | KEY:h) change_setting -1 ;;
		RIGHT | KEY:l | TAB | ENTER) change_setting 1 ;;
		KEY:s | ESC) SETTINGS=0 ;;
		EOF) return 1 ;;
		CTRLC | KEY:Q)
			host_exit quit
			return 1
			;;
		esac
		return 0
	fi

	case "$EV" in
	RESIZE | NONE) return 0 ;;
	EOF) return 1 ;;
	KEY:q)
		host_exit back
		return 1
		;;
	KEY:b)
		if ((HOSTED)); then
			host_exit back
			return 1
		fi
		;;
	CTRLC | KEY:Q)
		host_exit quit
		return 1
		;;
	ESC)
		# Esc closes an overlay first; on the bare list it drops the marks.
		if ((!HELP && !SETTINGS && NMARK > 0)); then
			MARKS=" "
			build_list
		fi
		HELP=0
		SETTINGS=0
		;;
	UP | KEY:k) move_sel -1 ;;
	DOWN | KEY:j) move_sel 1 ;;
	PGUP) move_sel -8 ;;
	PGDN) move_sel 8 ;;
	HOME | KEY:g) SEL=0 ;;
	END | KEY:G) SEL=$((COUNT > 0 ? COUNT - 1 : 0)) ;;
	LEFT | KEY:h | SHIFTTAB) cycle_sheet -1 ;;
	RIGHT | KEY:l | TAB) cycle_sheet 1 ;;
	KEY:[1-6]) set_sheet $((${EV#KEY:} - 1)) ;;
	ENTER | KEY:o) activate ;;
	KEY:t) toggle ;;
	KEY:R) restart ;;
	KEY:p) pause_key ;;
	KEY:K) do_kill ;;
	KEY:e)
		if ((SHEET == 0)) && need_engine && sel_gi; then do_shell "$GI"; else not_here e "shell works on a running container"; fi
		;;
	KEY:L) do_logs ;;
	KEY:x) do_clear_logs ;;
	KEY:H) do_history ;;
	"KEY: ") toggle_mark ;;
	KEY:a) mark_all ;;
	KEY:v) do_inspect ;;
	KEY:S) do_stats ;;
	KEY:X) do_context ;;
	KEY:i) new_item ;;
	KEY:d) do_remove ;;
	KEY:c) do_prune ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	KEY:/) SEARCHING=1 ;;
	KEY:s)
		SETTINGS=1
		HELP=0
		;;
	KEY:\?)
		HELP=$((!HELP))
		((HELP)) && SETTINGS=0
		;;
	MOUSE:*) handle_mouse "${EV#MOUSE:}" ;;
	esac
	return 0
}

# --- Non-interactive tables -------------------------------------------------
cell() { # var text width : left-aligned, cut to width (ASCII tables only)
	local _t=$2
	((${#_t} > $3)) && _t="${_t:0:$(($3 - 1))}~"
	printf -v "$1" '%-*s' "$3" "$_t"
}

print_plain() {
	# No theme here: this path also works when lib/tui.sh is not reachable.
	local i a b c d e rc=0
	docker_context
	scan_apply <<EOF
$(scan_job)
EOF
	[[ $ENGINE == ok ]] && extra_apply <<EOF
$(extra_job "$NRUN")
EOF
	printf '\n  %s %s\n' "DOCKER MANAGER" "$TOOLBOX_VERSION"
	if [[ $ENGINE != ok ]]; then
		printf '  engine: %s — %s\n\n' "$ENGINE" "$ENGINE_ERR"
		return 1
	fi
	printf '  engine %s (%s) · context %s · compose %s\n' "$ENGINE_VER" "$ENGINE_OS" "$CTX" "${COMPOSE_VER:-not found}"

	printf '\n  CONTAINERS (%s, %s running)\n' "${#C_ID[@]}" "$NRUN"
	printf '  %-28s %-10s %-8s %-30s %s\n' NAME STATE CPU IMAGE PORTS
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		cell a "${C_NAME[$i]}" 28
		cell b "${C_STATE[$i]}" 10
		cell c "${C_CPU[$i]:--}" 8
		cell d "${C_IMAGE[$i]}" 30
		ports_clean "${C_PORTS[$i]}"
		printf '  %s %s %s %s %s\n' "$a" "$b" "$c" "$d" "${PC:--}"
	done

	printf '\n  IMAGES (%s)\n' "${#I_ID[@]}"
	printf '  %-44s %-12s %-9s %-6s %s\n' IMAGE ID SIZE USED CREATED
	for ((i = 0; i < ${#I_ID[@]}; i++)); do
		cell a "${I_REPO[$i]}:${I_TAG[$i]}" 44
		printf '  %s %-12s %-9s %-6s %s\n' "$a" "${I_ID[$i]}" "${I_SIZE[$i]}" "${I_USED[$i]}" "${I_AGE[$i]}"
	done

	printf '\n  VOLUMES (%s)\n' "${#V_NAME[@]}"
	printf '  %-44s %-8s %-6s %s\n' NAME DRIVER USED PROJECT
	for ((i = 0; i < ${#V_NAME[@]}; i++)); do
		cell a "${V_NAME[$i]}" 44
		printf '  %s %-8s %-6s %s\n' "$a" "${V_DRV[$i]}" "${V_USED[$i]}" "${V_PROJ[$i]:--}"
	done

	printf '\n  NETWORKS (%s)\n' "${#N_NAME[@]}"
	printf '  %-28s %-10s %-8s %s\n' NAME DRIVER SCOPE USED
	for ((i = 0; i < ${#N_NAME[@]}; i++)); do
		cell a "${N_NAME[$i]}" 28
		printf '  %s %-10s %-8s %s\n' "$a" "${N_DRV[$i]}" "${N_SCOPE[$i]}" "${N_USED[$i]}"
	done

	printf '\n  COMPOSE (%s)\n' "${#P_NAME[@]}"
	printf '  %-32s %-8s %s\n' PROJECT RUNNING DIRECTORY
	for ((i = 0; i < ${#P_NAME[@]}; i++)); do
		cell a "${P_NAME[$i]}" 32
		printf '  %s %-8s %s\n' "$a" "${P_RUN[$i]}/${P_TOT[$i]}" "${P_WDIR[$i]}"
	done

	printf '\n  SYSTEM\n'
	printf '  %-16s %-7s %-7s %-10s %s\n' TYPE TOTAL ACTIVE SIZE RECLAIMABLE
	for ((i = 0; i < ${#D_TYPE[@]}; i++)); do
		printf '  %-16s %-7s %-7s %-10s %s\n' "${D_TYPE[$i]}" "${D_TOTAL[$i]:--}" \
			"${D_ACTIVE[$i]:--}" "${D_SIZE[$i]:--}" "${D_RECL[$i]:--}"
	done
	printf '\n  %s\n\n' "Run ./cli.sh docker in a terminal for the interactive UI."
	return "$rc"
}

usage() {
	sed -n '5,20p' "$SELF" | sed 's/^# \{0,1\}//'
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'docker: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'docker: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'docker: ./cli.sh docker --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="DOCKER MANAGER"
	TUI_DWG="DKR-002"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	refresh_size
	detect_os
	docker_context

	init_term
	refresh_size
	trap 'bg_cleanup; restore_term' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	build_list
	start_scan

	while :; do
		job_collect
		render
		if bg_busy; then EV_TICK=$TICK_TMO; else EV_TICK=0; fi
		read_ev || break
		if [[ $EV == TICK ]]; then
			spin_next
			continue
		fi
		TOAST_ACK=$TOAST # a key press has seen the current toast
		handle_ev || break
	done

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
	-l | --list)
		print_plain
		exit $?
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
