#!/usr/bin/env bash
# ============================================================================
#  DOCKER MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Containers, images, volumes, networks and compose projects from one screen.
#  Sheets 01 containers  02 images  03 volumes  04 networks
#         05 compose     06 system (disk usage, prune)
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  main action: shell/start · run · inspect · up/logs · prune
#         t start/stop  R restart  p pause/resume  K kill  d remove / down
#         e shell  L logs  x clear logs  v raw  I details  H history  S stats  X context
#         i new: run a container · pull an image · create volume/network
#         c prune (min. age)  Space mark  a all  r refresh  / find  ? help  s set
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll
#         click a sheet tab = switch
#  Flags  -l / --list   plain tables of every sheet (also used without a TTY)
#         --list --json the same as JSON, nothing cut
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Needs  the docker CLI and a running engine; compose v2 (or docker-compose)
#         for compose actions. Destructive actions always ask first.
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Docker Manager needs bash."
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

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- Docker access ----------------------------------------------------------
# dk / dk_tty (docker with Git Bash's path conversion off; winpty under
# mintty) live in lib/docker.sh, shared with the db tool. A lone copy of this
# folder has no lib/: --list then gets the one-line dk below (dk_tty is only
# used by the TUI, which needs the toolbox anyway).
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"
DK_LIB="${SCRIPT_DIR}/../../lib/docker.sh"
# shellcheck source=../../lib/docker.sh
[[ -r $DK_LIB ]] && . "$DK_LIB"
[[ -n ${_DK_LIB_LOADED:-} ]] || dk() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' docker "$@"; }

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

# Go templates for every listing. Fields are `|`-separated, and the one that
# may contain anything (the command) always comes last, so `read` keeps it
# whole. `|` cannot occur in names, states, ports, labels or sizes.
F_C='{{.ID}}|{{.Names}}|{{.State}}|{{.Image}}|{{.Status}}|{{.Ports}}|{{.Label "com.docker.compose.project"}}|{{.Label "com.docker.compose.project.working_dir"}}|{{.Label "com.docker.compose.project.config_files"}}|{{.Label "com.docker.compose.service"}}|{{.RunningFor}}|{{.Networks}}|{{.Mounts}}|{{.Command}}'
F_I='{{.ID}}|{{.Repository}}|{{.Tag}}|{{.Size}}|{{.CreatedSince}}'
F_V='{{.Name}}|{{.Driver}}|{{.Mountpoint}}|{{.Label "com.docker.compose.project"}}'
F_N='{{.ID}}|{{.Name}}|{{.Driver}}|{{.Scope}}|{{.Internal}}'
F_D='{{.Type}}|{{.TotalCount}}|{{.Active}}|{{.Size}}|{{.Reclaimable}}'
F_S='{{.ID}}|{{.CPUPerc}}|{{.MemUsage}}|{{.MemPerc}}|{{.NetIO}}|{{.BlockIO}}|{{.PIDs}}'
# One inspect call for the selected container (the background inspect job):
# header lines H/S/C/G/L (the last field of S and C takes the rest, so a "|"
# in an error or a workdir cannot shift the others), N entrypoint and D cmd
# as rest-of-line, then E env and B labels (also rest-of-line: values may
# hold "|"), M mounts (source last), T tmpfs mounts, W networks and P
# published ports, one per line.
F_X='{{printf "H|%s|%s|%s|%s|%s|%s|%s|%s|%s\n" .Id .Created .Image .Driver .Platform .RestartCount .SizeRw .SizeRootFs .Name}}{{printf "S|%s|%s|%s|%s|%v|%s|%s\n" .State.Status .State.StartedAt .State.FinishedAt .State.ExitCode .State.OOMKilled .State.Pid .State.Error}}{{printf "C|%s|%s|%s\n" .Config.User .Config.Hostname .Config.WorkingDir}}{{printf "N|"}}{{range $i,$e := .Config.Entrypoint}}{{if $i}} {{end}}{{$e}}{{end}}{{printf "\n"}}{{printf "D|"}}{{range $i,$e := .Config.Cmd}}{{if $i}} {{end}}{{$e}}{{end}}{{printf "\n"}}{{printf "G|%s|%s|%s|%s|%v|%s|%s|%s|%s|%s\n" .HostConfig.Memory .HostConfig.NanoCpus .HostConfig.RestartPolicy.Name .HostConfig.RestartPolicy.MaximumRetryCount .HostConfig.Privileged .HostConfig.NetworkMode .HostConfig.LogConfig.Type .HostConfig.PidMode .HostConfig.IpcMode .HostConfig.CpuShares}}{{with index .State "Health"}}{{printf "L|%s\n" .Status}}{{end}}{{range .Config.Env}}{{printf "E|%s\n" .}}{{end}}{{range $k,$v := .Config.Labels}}{{printf "B|%s=%s\n" $k $v}}{{end}}{{range .Mounts}}{{printf "M|%s|%s|" .Type .Destination}}{{with index . "Mode"}}{{.}}{{end}}{{printf "|"}}{{with index . "RW"}}{{.}}{{end}}{{printf "|"}}{{with index . "Name"}}{{.}}{{end}}{{printf "|%s\n" .Source}}{{end}}{{with index .HostConfig "Tmpfs"}}{{range $d,$o := .}}{{printf "T|%s|%s\n" $d $o}}{{end}}{{end}}{{range $n,$w := .NetworkSettings.Networks}}{{printf "W|%s|" $n}}{{with index $w "IPAddress"}}{{.}}{{end}}{{printf "|"}}{{with index $w "IPv6Address"}}{{.}}{{end}}{{printf "|"}}{{with index $w "MacAddress"}}{{.}}{{end}}{{printf "|"}}{{with index $w "Aliases"}}{{range $i,$a := .}}{{if $i}},{{end}}{{$a}}{{end}}{{end}}{{printf "\n"}}{{end}}{{range $p,$bs := .HostConfig.PortBindings}}{{range $bs}}{{printf "P|%s|%s|%s\n" $p .HostIp .HostPort}}{{end}}{{end}}'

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
TOAST_ACK=""
TUI_NAME="Docker Manager"
SUBTITLE="containers, images, volumes, networks, compose"
SHEET_FULL=(CONTAINERS IMAGES VOLUMES NETWORKS COMPOSE SYSTEM)
SHEET_ABBR=(CTRS IMGS VOLS NETS COMP SYS)
SHEET_COUNTED=(1 1 1 1 1 0)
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
JOB=""          # the running background job: scan | extra | act | inspect
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
NRUN=0
CNT=(0 0 0 0 0 0)

C_ID=() C_FULL=() C_NAME=() C_STATE=() C_IMAGE=() C_STATUS=() C_PORTS=()
C_PROJ=() C_WDIR=() C_CFG=() C_SVC=() C_AGE=() C_NETS=() C_MNT=() C_CMD=()
C_CPU=() C_MEM=() C_MEMP=() C_NETIO=() C_BLK=() C_PIDS=()
# CPU / memory % per refresh, kept across scans by full container id (the
# detail pane's sparklines): "v1 v2 …", oldest first, at most HS_KEEP values.
HS_ID=() HS_CPU=() HS_MEM=()
HS_KEEP=24
I_ID=() I_REPO=() I_TAG=() I_SIZE=() I_AGE=() I_USED=() I_USERS=()
V_NAME=() V_DRV=() V_MP=() V_PROJ=() V_USED=() V_USERS=()
N_ID=() N_NAME=() N_DRV=() N_SCOPE=() N_INT=() N_USED=() N_USERS=()
P_NAME=() P_WDIR=() P_CFG=() P_RUN=() P_TOT=() P_SVCS=()
D_TYPE=(Images Containers "Local Volumes" "Build Cache")
D_TOTAL=() D_ACTIVE=() D_SIZE=() D_RECL=()

# Per-container inspect cache, parallel to C_* (filled by the background
# inspect job for the selected container only; every scan clears it).
# X_ID[i] is the full id the row belongs to ("" = not fetched; fetched but
# unreadable leaves X_CREATED empty). List values (env, labels, mounts,
# networks, ports) are US-joined display strings.
US=$'\037'
X_ID=() X_CREATED=() X_IMGID=() X_DRIVER=() X_PLATFORM=() X_RSTART=()
X_SRW=() X_SROOT=() X_STATUS=() X_STARTED=() X_FINISHED=() X_EXIT=()
X_ERR=() X_OOM=() X_PID=() X_HEALTH=() X_USER=() X_HOST=()
X_WDIR=() X_ENTRY=() X_CMD=() X_MEMLIM=() X_NANO=() X_RESTART=()
X_RESTARTN=() X_PRIV=() X_NETMODE=() X_LOGDRV=() X_PIDMODE=() X_IPCMODE=()
X_SHARES=() X_ENV=() X_ENVN=() X_LABS=() X_LABN=() X_MNTS=() X_NETS=()
X_IP=() X_PORTS=()
INSP=0       # 1 while the structured inspect screen (I) is open
INSP_OFF=0   # its scroll offset
INSP_ID=""   # full id of the container it shows
INSP_WANT="" # full id a running inspect job is fetching
INSP_LINES=()
IDLE_EVERY=1 # idle ticks: sheet_idle starts the per-selection inspect job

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
	prog_total 6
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
			prog_step
			prog_step
		fi
		emit C "$o.c"
		emit M "$o.i"
		emit V "$o.l"
		emit N "$o.n"
		prog_step
		prog_step
		prog_step
		prog_step
	fi
	[[ $JD == */dkm.* ]] && rm -rf -- "$JD"
	return 0
}

# Phase 2: D|… per `system df` row, S|… per running container's stats.
extra_job() { # running-container count
	local o
	job_dir || return 0
	o="$JD/x"
	prog_total 2
	dk system df --format "$F_D" >"$o.d" 2>/dev/null &
	if ((${1:-0} > 0)); then
		dk stats --no-stream --no-trunc --format "$F_S" >"$o.s" 2>/dev/null &
	fi
	wait
	emit D "$o.d"
	emit S "$o.s"
	prog_step
	prog_step
	[[ $JD == */dkm.* ]] && rm -rf -- "$JD"
	return 0
}

# The per-selection inspect fetch: one `docker inspect` call (with sizes)
# for one container, printed in the F_X template above. Runs only when no
# scan/extra/act job is active (sheet_idle / job_collect start it).
inspect_job() { # full-id
	prog_total 1
	dk inspect --size --format "$F_X" "$1" 2>/dev/null
	prog_step
}

# A quick action (start, stop, …) run behind the spinner: "R|rc", then output.

stop_paused() { # id : a paused container must be resumed before it can stop
	dk unpause "$1" >/dev/null 2>&1
	dk stop "$1"
}

# --- Applying job output (fork-free) --------------------------------------------
scan_apply() { # stdin: scan_job output -> every list, then the derived counts
	local tag a b c d e f g h i j k l m n got=0
	C_ID=() C_FULL=() C_NAME=() C_STATE=() C_IMAGE=() C_STATUS=() C_PORTS=()
	C_PROJ=() C_WDIR=() C_CFG=() C_SVC=() C_AGE=() C_NETS=() C_MNT=() C_CMD=()
	X_ID=() X_CREATED=() X_IMGID=() X_DRIVER=() X_PLATFORM=() X_RSTART=()
	X_SRW=() X_SROOT=() X_STATUS=() X_STARTED=() X_FINISHED=() X_EXIT=()
	X_ERR=() X_OOM=() X_PID=() X_HEALTH=() X_USER=() X_HOST=()
	X_WDIR=() X_ENTRY=() X_CMD=() X_MEMLIM=() X_NANO=() X_RESTART=()
	X_RESTARTN=() X_PRIV=() X_NETMODE=() X_LOGDRV=() X_PIDMODE=() X_IPCMODE=()
	X_SHARES=() X_ENV=() X_ENVN=() X_LABS=() X_LABN=() X_MNTS=() X_NETS=()
	X_IP=() X_PORTS=()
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
		X_ID[i]="" X_CREATED[i]="" X_IMGID[i]="" X_DRIVER[i]="" X_PLATFORM[i]="" X_RSTART[i]=""
		X_SRW[i]="" X_SROOT[i]="" X_STATUS[i]="" X_STARTED[i]="" X_FINISHED[i]="" X_EXIT[i]=""
		X_ERR[i]="" X_OOM[i]="" X_PID[i]="" X_HEALTH[i]="" X_USER[i]="" X_HOST[i]=""
		X_WDIR[i]="" X_ENTRY[i]="" X_CMD[i]="" X_MEMLIM[i]="" X_NANO[i]="" X_RESTART[i]=""
		X_RESTARTN[i]="" X_PRIV[i]="" X_NETMODE[i]="" X_LOGDRV[i]="" X_PIDMODE[i]="" X_IPCMODE[i]=""
		X_SHARES[i]="" X_ENV[i]="" X_ENVN[i]=0 X_LABS[i]="" X_LABN[i]=0 X_MNTS[i]="" X_NETS[i]=""
		X_IP[i]="" X_PORTS[i]=""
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
				hist_push "${C_FULL[$i]}" "${b%%.*}" "${d%%.*}"
				break
			done
			;;
		esac
	done
	return 0
}

hist_push() { # full-id cpu% mem% : append one stats sample to the container's history
	local k n=${#HS_ID[@]} c=$2 m=$3
	[[ $c =~ ^[0-9]+$ ]] || c=0
	[[ $m =~ ^[0-9]+$ ]] || m=0
	for ((k = 0; k < n; k++)); do
		[[ ${HS_ID[$k]} == "$1" ]] && break
	done
	if ((k == n)); then
		HS_ID[k]=$1 HS_CPU[k]="" HS_MEM[k]=""
	fi
	set -- ${HS_CPU[k]} "$c"
	while (($# > HS_KEEP)); do shift; done
	HS_CPU[k]="$*"
	set -- ${HS_MEM[k]} "$m"
	while (($# > HS_KEEP)); do shift; done
	HS_MEM[k]="$*"
}

dk_kb() { # docker size ("1.94GB", "13.3kB", "0B") -> DKB in kB (decimal units, as docker prints them)
	local n f u
	DKB=0
	[[ $1 =~ ^([0-9]+)(\.([0-9]+))?([kKMGT]?B)$ ]] || return 1
	n=${BASH_REMATCH[1]}
	f="${BASH_REMATCH[3]}00"
	u=${BASH_REMATCH[4]}
	n=$((10#$n * 100 + 10#${f:0:2}))
	case $u in
	B) DKB=$((n / 100000)) ;;
	kB | KB) DKB=$((n / 100)) ;;
	MB) DKB=$((n * 10)) ;;
	GB) DKB=$((n * 10000)) ;;
	TB) DKB=$((n * 10000000)) ;;
	esac
	return 0
}

us_count() { # string -> UCNT (entries in a US-joined list; 0 when empty)
	local s=$1
	UCNT=0
	[[ -n $s ]] || return 0
	UCNT=1
	while [[ $s == *"$US"* ]]; do
		s=${s#*"$US"}
		UCNT=$((UCNT + 1))
	done
}

inspect_apply() { # stdin: inspect_job output -> the X_* row of its container
	local line tag rest a b c d e f g h i j idx=-1 env="" labs="" mnts="" nets="" ips="" ports="" nw="" m=""
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		[[ -n $line ]] || continue
		tag=${line%%|*}
		rest=${line#*|}
		case $tag in
		E)
			# A US inside a value would corrupt the split/count: show it as ?
			rest=${rest//$US/?}
			((idx >= 0)) && env+="${env:+$US}$rest"
			continue
			;;
		B)
			rest=${rest//$US/?}
			((idx >= 0)) && labs+="${labs:+$US}$rest"
			continue
			;;
		N)
			((idx >= 0)) && X_ENTRY[idx]=$rest
			continue
			;;
		D)
			((idx >= 0)) && X_CMD[idx]=$rest
			continue
			;;
		esac
		# Per-tag arity: the last variable keeps the rest of the line, so a
		# "|" in an error/workdir/source cannot shift the earlier fields.
		case $tag in
		H)
			IFS='|' read -r _ a b c d e f g h i <<<"$line"
			for ((i = 0; i < ${#C_FULL[@]}; i++)); do
				[[ ${C_FULL[$i]} == "$a" ]] && idx=$i && break
			done
			((idx >= 0)) || continue
			X_ID[idx]=$a X_CREATED[idx]=$b X_IMGID[idx]=${c#sha256:}
			X_DRIVER[idx]=$d X_PLATFORM[idx]=$e X_RSTART[idx]=$f
			X_SRW[idx]=$g X_SROOT[idx]=$h
			X_STATUS[idx]="" X_STARTED[idx]="" X_FINISHED[idx]="" X_EXIT[idx]=""
			X_ERR[idx]="" X_OOM[idx]="" X_PID[idx]="" X_HEALTH[idx]=""
			X_USER[idx]="" X_HOST[idx]="" X_WDIR[idx]=""
			X_ENTRY[idx]="" X_CMD[idx]="" X_MEMLIM[idx]="" X_NANO[idx]=""
			X_RESTART[idx]="" X_RESTARTN[idx]="" X_PRIV[idx]="" X_NETMODE[idx]=""
			X_LOGDRV[idx]="" X_PIDMODE[idx]="" X_IPCMODE[idx]="" X_SHARES[idx]=""
			X_ENV[idx]="" X_ENVN[idx]=0 X_LABS[idx]="" X_LABN[idx]=0
			X_MNTS[idx]="" X_NETS[idx]="" X_IP[idx]="" X_PORTS[idx]=""
			env="" labs="" mnts="" nets="" ips="" ports=""
			;;
		S)
			IFS='|' read -r _ a b c d e f g <<<"$line"
			((idx >= 0)) && {
				X_STATUS[idx]=$a X_STARTED[idx]=$b X_FINISHED[idx]=$c
				X_EXIT[idx]=$d X_OOM[idx]=$e X_PID[idx]=$f X_ERR[idx]=$g
			}
			;;
		C)
			IFS='|' read -r _ a b c <<<"$line"
			((idx >= 0)) && {
				X_USER[idx]=$a X_HOST[idx]=$b X_WDIR[idx]=$c
			}
			;;
		G)
			IFS='|' read -r _ a b c d e f g h i j <<<"$line"
			((idx >= 0)) && {
				X_MEMLIM[idx]=$a X_NANO[idx]=$b X_RESTART[idx]=$c X_RESTARTN[idx]=$d
				X_PRIV[idx]=$e X_NETMODE[idx]=$f X_LOGDRV[idx]=$g X_PIDMODE[idx]=$h
				X_IPCMODE[idx]=$i X_SHARES[idx]=$j
			}
			;;
		L)
			IFS='|' read -r _ a <<<"$line"
			((idx >= 0)) && X_HEALTH[idx]=$a
			;;
		M)
			((idx >= 0)) || continue
			IFS='|' read -r _ a b c d e f <<<"$line"
			# a=type b=dest c=mode d=rw e=name f=source(rest)
			m="$b <- $f ($a"
			[[ $d == true ]] && m+=", rw" || m+=", ro"
			[[ -n $e ]] && m+=" · $e"
			m+=")"
			m=${m//$US/?}
			mnts+="${mnts:+$US}$m"
			;;
		T)
			((idx >= 0)) || continue
			IFS='|' read -r _ a b <<<"$line"
			# a=dest b=options(rest): tmpfs mounts are not in .Mounts
			m="$a <- tmpfs"
			[[ -n $b ]] && m+=" ($b)"
			m=${m//$US/?}
			mnts+="${mnts:+$US}$m"
			;;
		W)
			((idx >= 0)) || continue
			IFS='|' read -r _ a b c d e <<<"$line"
			# a=name b=ip c=ipv6 d=mac e=aliases(rest)
			nw="$a"
			[[ -n $b ]] && nw+=" $b"
			[[ -n $c ]] && nw+=" $c"
			[[ -n $d ]] && nw+=" $d"
			[[ -n $e ]] && nw+=" (aliases: $e)"
			nw=${nw//$US/?}
			nets+="${nets:+$US}$nw"
			if [[ -n $b ]]; then
				[[ -n $ips ]] && ips+=","
				ips+="$b"
			fi
			if [[ -n $c ]]; then
				[[ -n $ips ]] && ips+=","
				ips+="$c"
			fi
			;;
		P)
			((idx >= 0)) || continue
			IFS='|' read -r _ a b c <<<"$line"
			# a=containerport b=hostip c=hostport
			if [[ -n $b ]]; then m="$b:$c -> $a"; else m="$c -> $a"; fi
			m=${m//$US/?}
			ports+="${ports:+$US}$m"
			;;
		esac
	done
	if ((idx < 0)); then
		# no H line: the container vanished or inspect failed. Mark the
		# attempted id so the idle tick does not retry every second; the
		# next scan clears the mark.
		[[ -n $INSP_WANT ]] || return 0
		for ((i = 0; i < ${#C_FULL[@]}; i++)); do
			[[ ${C_FULL[$i]} == "$INSP_WANT" ]] && X_ID[i]=$INSP_WANT
		done
		return 0
	fi
	X_ENV[idx]=$env X_LABS[idx]=$labs X_MNTS[idx]=$mnts X_NETS[idx]=$nets
	X_IP[idx]=$ips X_PORTS[idx]=$ports
	us_count "$env"
	X_ENVN[idx]=$UCNT
	us_count "$labs"
	X_LABN[idx]=$UCNT
	return 0
}

# --- Job control (main loop side) -----------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	local full=0 # version + compose probe only when they are unknown or stale
	[[ $ENGINE != ok || $ENGINE_VER == "…" ]] && full=1
	BUSY_MSG="reading Docker state…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	prog_begin
	bg_start scan_job "$full" && return 0
	JOB="" # no temp dir for a job: read in the foreground instead
	scan_apply <<EOF
$(scan_job "$full")
EOF
	prog_end
	LOADED=1
	build_list
}

start_extra() {
	EXTRA_PENDING=1
	BUSY_MSG="measuring disk usage and stats…"
	JOB=extra
	prog_begin
	bg_start extra_job "$NRUN" || {
		JOB=""
		EXTRA_PENDING=0
		prog_end
	}
}

want_inspect() { # -> WANT_ID when the shown container's inspect data is due
	WANT_ID=""
	[[ $ENGINE == ok ]] || return 1
	local tgt="" i
	if ((INSP)); then
		tgt=$INSP_ID
	else
		((SHEET == 0)) || return 1
		sel_gi || return 1
		tgt=${C_FULL[$GI]}
	fi
	[[ -n $tgt ]] || return 1
	for ((i = 0; i < ${#C_FULL[@]}; i++)); do
		[[ ${C_FULL[$i]} == "$tgt" ]] || continue
		[[ ${X_ID[$i]:-} == "$tgt" ]] && return 1 # fetched (or failed) already
		WANT_ID=$tgt
		return 0
	done
	return 1
}

start_inspect() { # full id
	[[ -n $1 ]] || return 1
	INSP_WANT=$1
	JOB=inspect
	BUSY_MSG="reading container details…"
	prog_begin
	if bg_start inspect_job "$1"; then
		return 0
	fi
	JOB=""
	INSP_WANT=""
	prog_end
	inspect_skip "$1"
}

inspect_skip() { # full id : no data (no job, it died, Esc) — mark it attempted
	# so the idle tick does not retry every second; the next scan clears it.
	local i
	for ((i = 0; i < ${#C_FULL[@]}; i++)); do
		[[ ${C_FULL[$i]} == "$1" ]] && X_ID[i]=$1
	done
	return 0
}

sheet_idle() { # EV=TICK while idle: fetch inspect data for the selection
	want_inspect || return 1
	start_inspect "$WANT_ID"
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
	inspect)
		if ((rc == 0)); then inspect_apply <"$BG_OUT"; else inspect_skip "$INSP_WANT"; fi
		INSP_WANT=""
		# The selection may have moved on while this ran: fetch the new
		# container now instead of one call per keypress.
		want_inspect && start_inspect "$WANT_ID"
		;;
	esac
	return 0
}

# --- Lists ------------------------------------------------------------------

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

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(NAME STATE CPU IMAGE:28 PORTS:26 STATUS:24) ;;
	1) COLH=(IMAGE STATE SIZE CREATED:14 "USED BY:28") ;;
	2) COLH=(VOLUME STATE DRIVER "USED BY:28" PROJECT:20) ;;
	3) COLH=(NETWORK STATE DRIVER "USED BY:28" SCOPE:6) ;;
	4) COLH=(PROJECT STATE UP FOLDER:48) ;;
	5) COLH=(TYPE RECLAIM SIZE ACTIVE:9:r) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1
	case $SHEET in
	0)
		ports_clean "${C_PORTS[i]}"
		ROWC=("${C_IMAGE[i]}" "${PC//0.0.0.0:/}" "${C_STATUS[i]}")
		;;
	1) ROWC=("${I_AGE[i]}" "${I_USERS[i]//,/, }") ;;
	2) ROWC=("${V_USERS[i]//,/, }" "${V_PROJ[i]}") ;;
	3) ROWC=("${N_USERS[i]//,/, }" "${N_SCOPE[i]}") ;;
	4) ROWC=("${P_WDIR[i]}") ;;
	5) [[ -n ${D_TOTAL[i]:-} ]] && ROWC=("${D_ACTIVE[i]:-0}/${D_TOTAL[i]}") ;;
	esac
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

jump_to() { # container index -> JT : the logs tool (search, error counts, saved searches)
	JT=""
	((SHEET == 0)) && JT=logs
	return 0
}

det_container() {
	local i=$1 st=${C_STATE[$1]} p s n
	det_head "${C_NAME[$i]}"
	det_field image "${C_IMAGE[$i]}"
	det_field id "${C_ID[$i]}"
	ctr_code "$st"
	det_state "$SC" "$st"
	det_field status "${C_STATUS[$i]}"
	# Inspect-derived state (only once the background fetch landed).
	if [[ ${X_ID[$i]:-} == "${C_FULL[$i]}" && -n ${X_CREATED[$i]:-} ]]; then
		[[ -n ${X_HEALTH[$i]} ]] && det_field health "${X_HEALTH[$i]}"
		[[ ${X_RSTART[$i]:-} =~ ^[0-9]+$ && ${X_RSTART[$i]} != 0 ]] && det_field restarts "${X_RSTART[$i]}"
		[[ ${X_EXIT[$i]:-} =~ ^[0-9]+$ && ${X_EXIT[$i]} != 0 ]] && det_field exit "${X_EXIT[$i]}"
		[[ ${X_OOM[$i]:-} == true ]] && det_field oom "killed"
		[[ -n ${X_ERR[$i]} ]] && det_field error "${X_ERR[$i]}"
	fi
	ports_clean "${C_PORTS[$i]}"
	det_list ports "$PC" ", "
	[[ -n ${C_PROJ[$i]} ]] && det_field compose "${C_PROJ[$i]}${C_SVC[$i]:+ / ${C_SVC[$i]}}"
	det_field created "${C_AGE[$i]}"
	if [[ $st == running ]]; then
		det_sub "resources"
		if ((EXTRA_PENDING)); then
			det_field cpu "…"
			det_field memory "…"
		elif [[ -n ${C_CPU[$i]} ]]; then
			p=${C_CPU[$i]%%.*}
			if [[ $p =~ ^[0-9]+$ ]]; then
				det_meter_row cpu "$p" "${C_CPU[$i]} · ${C_PIDS[$i]} pids"
			else
				det_field cpu "${C_CPU[$i]} · ${C_PIDS[$i]} pids"
			fi
			p=${C_MEMP[$i]%%.*}
			if [[ $p =~ ^[0-9]+$ ]]; then
				det_meter_row memory "$p" "${C_MEM[$i]} (${C_MEMP[$i]})"
			elif [[ -n ${C_MEMP[$i]} ]]; then
				det_field memory "${C_MEM[$i]} (${C_MEMP[$i]})"
			fi
			det_field net "${C_NETIO[$i]}"
			det_field disk "${C_BLK[$i]}"
			# History over the refreshes (r, actions): shown from two samples.
			for ((n = 0; n < ${#HS_ID[@]}; n++)); do
				[[ ${HS_ID[$n]} == "${C_FULL[$i]}" ]] || continue
				if [[ ${HS_CPU[$n]} == *" "* ]]; then
					det_spark_row "cpu hist" "HS_CPU[$n]" "${C_CPU[$i]}" 100
					det_spark_row "mem hist" "HS_MEM[$n]" "${C_MEMP[$i]}" 100
				fi
				break
			done
		fi
	fi
	# The rest of the inspect record. Env values stay out of the pane (a
	# count stands in); the full data is on the I screen and in v.
	if [[ ${X_ID[$i]:-} == "${C_FULL[$i]}" && -n ${X_CREATED[$i]:-} ]]; then
		det_sub "config"
		s=${X_STARTED[$i]}
		[[ -n $s && $s != 0001-* ]] && det_field started "${s:0:10} ${s:11:5}"
		[[ -n ${X_IP[$i]:-} ]] && det_list ip "${X_IP[$i]}" ","
		[[ -n ${X_IMGID[$i]} ]] && det_field "image id" "${X_IMGID[$i]:0:12}"
		if [[ ${X_SRW[$i]:-} =~ ^[0-9]+$ && ${X_SRW[$i]} != 0 ]]; then
			kb_human $((X_SRW[i] / 1024))
			det_field writable "$KBH"
		fi
		if [[ ${X_MEMLIM[$i]:-} =~ ^[0-9]+$ && ${X_MEMLIM[$i]} != 0 ]]; then
			kb_human $((X_MEMLIM[i] / 1024))
			det_field "mem limit" "$KBH"
		fi
		n=${X_NANO[$i]:-}
		if [[ $n =~ ^[0-9]+$ && $n != 0 ]]; then
			det_field "cpu limit" "$((n / 1000000000)).$((n % 1000000000 / 100000000)) CPU"
		fi
		if [[ -n ${X_RESTART[$i]} ]]; then
			s=${X_RESTART[$i]}
			[[ ${X_RESTARTN[$i]:-} =~ ^[0-9]+$ && ${X_RESTARTN[$i]} != 0 ]] && s+=" (max ${X_RESTARTN[$i]})"
			det_field restart "$s"
		fi
		[[ -n ${X_NETMODE[$i]} && ${X_NETMODE[$i]} != default ]] && det_field "net mode" "${X_NETMODE[$i]}"
		[[ -n ${X_LOGDRV[$i]} && ${X_LOGDRV[$i]} != json-file ]] && det_field log "${X_LOGDRV[$i]}"
		[[ ${X_PRIV[$i]:-} == true ]] && det_field privileged "yes"
		[[ -n ${X_USER[$i]} ]] && det_field user "${X_USER[$i]}"
	fi
	det_sub "attached"
	det_list network "${C_NETS[$i]}" ","
	if [[ ${X_ID[$i]:-} == "${C_FULL[$i]}" && -n ${X_MNTS[$i]:-} ]]; then
		det_list mounts "${X_MNTS[$i]}" "$US"
	else
		det_list mounts "${C_MNT[$i]}" ","
	fi
	if [[ ${X_ID[$i]:-} == "${C_FULL[$i]}" ]]; then
		if [[ -n ${X_CREATED[$i]:-} ]]; then
			det_field env "${X_ENVN[$i]:-0} vars · I inspect"
			((${X_LABN[$i]:-0} > 0)) && det_field labels "${X_LABN[$i]}"
		else
			det_field env "… · I inspect"
		fi
	elif [[ $JOB == inspect && $INSP_WANT == "${C_FULL[$i]}" ]]; then
		det_field env "… · I inspect"
	fi
	det_field command "${C_CMD[$i]}"
	cta_mark
	case $st in
	running)
		dl_cta g running "shell"
		dl_keys "t|stop" "R|restart" "p|pause" "L|logs" "x|clear logs" "I|inspect" "v|raw JSON" "K|kill" "d|remove" "Space|mark" "O|open logs tool"
		;;
	paused)
		dl_cta y paused "resume"
		dl_keys "t|stop" "L|logs" "x|clear logs" "I|inspect" "v|raw JSON" "K|kill" "d|remove" "Space|mark" "O|open logs tool"
		;;
	*)
		dl_cta d "$st" "start"
		dl_keys "L|logs" "x|clear logs" "I|inspect" "v|raw JSON" "d|remove" "Space|mark" "O|open logs tool"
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
	det_image_sizes "$i"
	cta_mark
	dl_cta "$code" "$st" "run a container"
	dl_keys "i|pull" "H|history" "v|inspect" "d|remove" "c|prune" "Space|mark"
}

det_image_sizes() { # index : this image's share of all images, and the largest five
	# Sizes overlap (shared layers), so the share is of the listed sizes, as
	# `docker images` prints them; the bars place the selection (accent)
	# among the biggest.
	local i=$1 k n=${#I_ID[@]} tot=0 top j nm code
	local -a kbs=() items=() order=()
	for ((k = 0; k < n; k++)); do
		dk_kb "${I_SIZE[$k]}" || DKB=0
		kbs[k]=$DKB
		tot=$((tot + DKB))
	done
	((tot > 0 && n > 1)) || return 0
	kb_human "$tot"
	det_meter_row share $((kbs[i] * 100 / tot)) "$((kbs[i] * 100 / tot))% of $KBH" d
	for ((j = 0; j < 5 && j < n; j++)); do
		top=-1
		for ((k = 0; k < n; k++)); do
			[[ " ${order[*]-} " == *" $k "* ]] && continue
			if ((top < 0)); then top=$k; elif ((kbs[k] > kbs[top])); then top=$k; fi
		done
		order+=("$top")
	done
	[[ " ${order[*]} " == *" $i "* ]] || order[${#order[@]} - 1]=$i
	det_sub "largest images"
	for k in "${order[@]}"; do
		if [[ ${I_REPO[$k]} == "<none>" ]]; then nm="<none>"; else nm="${I_REPO[$k]}:${I_TAG[$k]}"; fi
		code=c
		((k == i)) && code=a
		items+=("$nm|${kbs[k]}|${I_SIZE[$k]}|$code")
	done
	det_bars 0 "${items[@]}"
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
	case ${N_INT[$i]} in
	1 | true) det_field internal "yes (no way out to the internet)" ;;
	*) det_field internal no ;;
	esac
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
	local nr=0 np=0 nx=0
	for j in ${P_SVCS[$i]}; do
		case ${C_STATE[$j]} in
		running) nr=$((nr + 1)) ;;
		paused | restarting) np=$((np + 1)) ;;
		*) nx=$((nx + 1)) ;;
		esac
	done
	det_stack services "running|$nr|g|$nr" "paused|$np|y|$np" "stopped|$nx|d|$nx"
	local lbl svc first=""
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

det_disk_usage() { # the docker df rows as one stack, then reclaimable bars
	((EXTRA_PENDING)) && return 0
	local k n=${#D_TYPE[@]} r
	local -a parts=() bars=() codes=(c a y d)
	for ((k = 0; k < n; k++)); do
		dk_kb "${D_SIZE[$k]:-}" || continue
		parts+=("${D_TYPE[$k]}|$DKB|${codes[k]:-m}|${D_SIZE[$k]}")
		r=${D_RECL[$k]:-}
		r=${r%% *}
		dk_kb "$r" || continue
		bars+=("${D_TYPE[$k]}|$DKB|$r|y")
	done
	((${#parts[@]})) || return 0
	det_sub "disk usage"
	det_stack used "${parts[@]}"
	((${#bars[@]})) || return 0
	det_sub "reclaimable"
	det_bars 0 "${bars[@]}"
}

det_system() {
	local i=$1 n=${#D_TYPE[@]} act=prune p rp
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
			rp=${D_RECL[$i]:--}
			p=${rp##*(}
			p=${p%%)*}
			p=${p%%%}
			if [[ $p =~ ^[0-9]+$ ]]; then
				det_meter_row reclaim "$p" "$rp"
			else
				det_field reclaim "$rp"
			fi
		fi
	fi
	det_disk_usage
	DL+=("")
	det_field engine "$ENGINE_VER${ENGINE_OS:+ ($ENGINE_OS)}"
	det_field context "$CTX"
	det_field compose "${COMPOSE_VER:-not found}"
	cta_mark
	dl_cta y reclaim "$act"
	dl_keys "x|clear all logs" "v|engine info" "S|live stats" "X|context"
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
	det_trim "${1:-0}"
}

# --- Structured inspect screen (I): the full record of one container --------
# A scrollable full-screen view (DESIGN.md §5 "Inspect sub-view") built from
# the X_* cache the background inspect job filled. Env values are shown in
# full here (and in the raw v pager) and nowhere else. Every line passes
# ctl_clean: env values and labels are other programs' text.
insp_head() { # text : a section heading line
	INSP_LINES+=("")
	INSP_LINES+=("${B}${A}$1${R}")
}

insp_f() { # label value : one aligned field line
	local lbl v
	printf -v lbl '%-14s' "$1"
	ctl_clean v "$2"
	INSP_LINES+=("${DI}${lbl}${R}${MU}${v}${R}")
}

insp_raw() { # text : a full-width line (an env/label/mount/network entry)
	local v
	ctl_clean v "$1"
	INSP_LINES+=("  ${TX}${v}${R}")
}

insp_us_list() { # US-joined list : one insp_raw per entry ("(none)" if empty)
	local s=$1 v n=0
	while [[ -n $s ]]; do
		v=${s%%"$US"*}
		if [[ $v == "$s" ]]; then s=""; else s=${s#*"$US"}; fi
		insp_raw "$v"
		n=$((n + 1))
	done
	((n > 0)) || insp_raw "(none)"
}

insp_when() { # ISO timestamp -> "YYYY-MM-DD HH:MM:SS" ("" for the zero time)
	local s=$1
	[[ -n $s && $s != 0001-* ]] || {
		printf -v "$2" '%s' ''
		return
	}
	printf -v "$2" '%s %s' "${s:0:10}" "${s:11:8}"
}

insp_build() { # -> INSP_LINES for INSP_ID
	INSP_LINES=()
	local i=-1 j s t tn ti
	for ((j = 0; j < ${#C_FULL[@]}; j++)); do
		[[ ${C_FULL[$j]} == "$INSP_ID" ]] && i=$j && break
	done
	if ((i < 0)); then
		INSP_LINES+=("${DI}container not in the list any more${R}")
		INSP_LINES+=("${TX}Esc${R}${DI} back — ${R}${B}r${R}${DI} rescans after returning${R}")
		return
	fi
	ctl_clean tn "${C_NAME[$i]}"
	ctl_clean ti "${C_IMAGE[$i]}"
	INSP_LINES+=("${B}${A}${tn}${R}${DI} · ${C_ID[$i]} · ${ti}${R}")
	if [[ ${X_ID[$i]:-} != "${C_FULL[$i]}" ]]; then
		if [[ $JOB == inspect && $INSP_WANT == "$INSP_ID" ]]; then
			INSP_LINES+=("${DI}reading container details…${R}")
		else
			INSP_LINES+=("${DI}no inspect data yet — it loads for the selected container; ${R}${B}v${R}${DI} shows the raw inspect${R}")
		fi
		return
	fi
	if [[ -z ${X_CREATED[$i]:-} ]]; then
		INSP_LINES+=("${DI}could not read the details — ${R}${B}v${R}${DI} shows the raw inspect; ${R}${B}r${R}${DI} tries again after a rescan${R}")
		return
	fi
	insp_head "STATE"
	insp_f status "${X_STATUS[$i]}"
	insp_when "${X_STARTED[$i]}" t
	[[ -n $t ]] && insp_f started "$t"
	insp_when "${X_FINISHED[$i]}" t
	[[ -n $t ]] && insp_f finished "$t"
	insp_f "exit code" "${X_EXIT[$i]:--}"
	insp_f "oom killed" "${X_OOM[$i]:--}"
	[[ -n ${X_HEALTH[$i]} ]] && insp_f health "${X_HEALTH[$i]}"
	[[ -n ${X_PID[$i]} && ${X_PID[$i]} != 0 ]] && insp_f pid "${X_PID[$i]}"
	insp_f restarts "${X_RSTART[$i]:--}"
	[[ -n ${X_ERR[$i]} ]] && insp_f error "${X_ERR[$i]}"
	insp_head "CONFIG"
	insp_f image "${C_IMAGE[$i]}"
	insp_f "image id" "${X_IMGID[$i]:--}"
	insp_when "${X_CREATED[$i]}" t
	insp_f created "$t"
	insp_f platform "${X_PLATFORM[$i]:--}"
	insp_f driver "${X_DRIVER[$i]:--}"
	insp_f user "${X_USER[$i]:--}"
	insp_f hostname "${X_HOST[$i]:--}"
	insp_f workdir "${X_WDIR[$i]:--}"
	insp_f entrypoint "${X_ENTRY[$i]:--}"
	insp_f cmd "${X_CMD[$i]:--}"
	insp_head "ENVIRONMENT (${X_ENVN[$i]:-0})"
	insp_us_list "${X_ENV[$i]:-}"
	insp_head "LABELS (${X_LABN[$i]:-0})"
	insp_us_list "${X_LABS[$i]:-}"
	insp_head "MOUNTS"
	insp_us_list "${X_MNTS[$i]:-}"
	insp_head "NETWORKS"
	insp_us_list "${X_NETS[$i]:-}"
	insp_head "PORTS"
	insp_us_list "${X_PORTS[$i]:-}"
	insp_head "HOST"
	if [[ ${X_MEMLIM[$i]:-} =~ ^[0-9]+$ && ${X_MEMLIM[$i]} != 0 ]]; then
		kb_human $((X_MEMLIM[i] / 1024))
		insp_f "memory limit" "$KBH"
	else
		insp_f "memory limit" "unlimited"
	fi
	s=${X_NANO[$i]:-}
	if [[ $s =~ ^[0-9]+$ && $s != 0 ]]; then
		insp_f "cpu limit" "$((s / 1000000000)).$((s % 1000000000 / 100000000)) CPU"
	else
		insp_f "cpu limit" "unlimited"
	fi
	insp_f "cpu shares" "${X_SHARES[$i]:--}"
	s=${X_RESTART[$i]:-}
	[[ ${X_RESTARTN[$i]:-} =~ ^[0-9]+$ && ${X_RESTARTN[$i]} != 0 ]] && s+=" (max ${X_RESTARTN[$i]})"
	insp_f "restart policy" "${s:--}"
	insp_f privileged "${X_PRIV[$i]:--}"
	insp_f "network mode" "${X_NETMODE[$i]:--}"
	insp_f "pid mode" "${X_PIDMODE[$i]:--}"
	insp_f "ipc mode" "${X_IPCMODE[$i]:--}"
	insp_f "log driver" "${X_LOGDRV[$i]:--}"
	if [[ ${X_SRW[$i]:-} =~ ^[0-9]+$ && ${X_SRW[$i]} != 0 ]] || [[ ${X_SROOT[$i]:-} =~ ^[0-9]+$ && ${X_SROOT[$i]} != 0 ]]; then
		insp_head "SIZE"
		if [[ ${X_SRW[$i]:-} =~ ^[0-9]+$ && ${X_SRW[$i]} != 0 ]]; then
			kb_human $((X_SRW[i] / 1024))
			insp_f writable "$KBH"
		fi
		if [[ ${X_SROOT[$i]:-} =~ ^[0-9]+$ && ${X_SROOT[$i]} != 0 ]]; then
			kb_human $((X_SROOT[i] / 1024))
			insp_f rootfs "$KBH"
		fi
	fi
}

insp_legend() { # width -> KEYS: the inspect screen's footer keys, fitted
	local cols=$1 p k a pl plain="" out=""
	local -a pp=("↑↓|scroll" "PgUp/PgDn|page" "v|raw inspect" "Esc|back" "g/G|top/bottom" "Q|quit all")
	for p in "${pp[@]}"; do
		k=${p%%|*}
		a=${p#*|}
		pl="$k $a"
		if [[ -z $plain ]]; then
			plain=$pl
			out="${B}${k}${R}${DI} ${a}${R}"
		elif ((${#plain} + 2 + ${#pl} <= cols - 3)); then
			plain+="  $pl"
			out+="${DI}  ·  ${R}${B}${k}${R}${DI} ${a}${R}"
		else
			break
		fi
	done
	KEYS="  $out"
}

insp_render() {
	get_size
	local cols=$COLS rows=$ROWS compact=0
	[[ $DENSITY == compact ]] && compact=1
	[[ $DENSITY == auto ]] && ((cols < 64 || rows < 16)) && compact=1
	L=()
	if ((compact)); then
		if ((cols < 40 || rows < 8)); then
			small_notice "compact mode needs 40×8 (now ${cols}×${rows})."
			while ((${#L[@]} < rows)); do L+=(""); done
			draw_frame
			return
		fi
	else
		if ((cols < 64 || rows < 16)); then
			small_notice "this UI needs at least 64×16 (now ${cols}×${rows})."
			while ((${#L[@]} < rows)); do L+=(""); done
			draw_frame
			return
		fi
	fi
	local _r _s txt k vis maxoff
	insp_build
	if ((compact)); then
		hdr_ver "$cols" "${TUI_TITLE}" "${OS_NAME}"
		spread_to _s "  ${TITLEG}${R}  ${HV}" "  ${TUI_TITLE}  ${HVP}" \
			"${DI}${OS_NAME}${R}" "${OS_NAME}" "$cols"
		L+=("$_s")
		rule_to _r "$cols"
		L+=("${RU}${_r}${R}")
		TAB_Y=3
		sheet_tabs
		spread_to _s "$TB" "$TBP" "" "" "$cols"
		L+=("$_s")
		L+=("${RU}${_r}${R}")
		vis=$((rows - 6))
		((vis < 1)) && vis=1
		maxoff=$((${#INSP_LINES[@]} - vis))
		((maxoff < 0)) && maxoff=0
		((INSP_OFF > maxoff)) && INSP_OFF=$maxoff
		((INSP_OFF < 0)) && INSP_OFF=0
		for ((k = INSP_OFF; k < INSP_OFF + vis; k++)); do
			if ((k < ${#INSP_LINES[@]})); then
				clip_to txt "${INSP_LINES[$k]}" $((cols - 3))
				L+=("  ${txt}")
			else
				L+=("")
			fi
		done
		L+=("${RU}${_r}${R}")
		if bg_busy || [[ -n $TOAST && $TOAST != "$TOAST_ACK" ]]; then
			sheet_status "$cols"
			clip_to txt "$ST_C" $((cols - 1))
			L+=("$txt")
		else
			insp_legend "$cols"
			clip_to txt "$KEYS" $((cols - 1))
			L+=("$txt")
		fi
		SL_ROW=${#L[@]}
		SL_COLS=$cols
		SL_COMPACT=1
	else
		local lw=$((cols * 46 / 100))
		((lw < 36)) && lw=36
		((lw > cols - 26)) && lw=$((cols - 26))
		dwg_tag
		hdr_ver "$cols" "${TUI_TITLE}" "${DWP}${OS_NAME} · ${SHELL_NAME}"
		spread_to _s "  ${TITLEG}${R}  ${HV}" "  ${TUI_TITLE}  ${HVP}" \
			"${DW}${DI}${OS_NAME}${R} ${RU}·${R} ${DI}${SHELL_NAME}${R}" "${DWP}${OS_NAME} · ${SHELL_NAME}" "$cols"
		L+=("$_s")
		header_right2 "$cols"
		spread_to _s "  ${DI}${SUBTITLE}${R}" "  ${SUBTITLE}" "$H2" "$H2P" "$cols"
		L+=("$_s")
		rule_to _r "$cols"
		L+=("${RU}${_r}${R}")
		local content_end=$((rows - 3))
		TAB_Y=4
		LIST_TOP=6
		LIST_BOTTOM=$content_end
		sheet_tabs
		spread_to _s "$TB" "$TBP" "" "" "$cols"
		L+=("$_s")
		joint_rule_to _r "$cols" "$lw" "┬"
		L+=("${RU}${_r}${R}")
		vis=$((content_end - 6 + 1))
		((vis < 1)) && vis=1
		maxoff=$((${#INSP_LINES[@]} - vis))
		((maxoff < 0)) && maxoff=0
		((INSP_OFF > maxoff)) && INSP_OFF=$maxoff
		((INSP_OFF < 0)) && INSP_OFF=0
		for ((k = INSP_OFF; k < INSP_OFF + vis; k++)); do
			if ((k < ${#INSP_LINES[@]})); then
				clip_to txt "${INSP_LINES[$k]}" $((cols - 3))
				L+=("  ${txt}")
			else
				L+=("")
			fi
		done
		joint_rule_to _r "$cols" "$lw" "┴"
		L+=("${RU}${_r}${R}")
		insp_legend "$cols"
		clip_to txt "$KEYS" $((cols - 1))
		L+=("$txt")
		sheet_status_line "$cols"
		L+=("$SL")
		SL_ROW=${#L[@]}
		SL_COLS=$cols
		SL_COMPACT=0
	fi
	while ((${#L[@]} < rows)); do L+=(""); done
	draw_frame
}

insp_open() { # I : open the structured inspect screen for the container
	need_engine || return
	if ((SHEET != 0)); then
		not_here I "the inspect screen works on containers — v shows the raw inspect"
		return
	fi
	sel_gi || return
	INSP=1
	INSP_OFF=0
	INSP_ID=${C_FULL[$GI]}
	[[ -z $JOB ]] && want_inspect && start_inspect "$WANT_ID"
}

insp_ev() { # keys while the inspect screen is open (checked before sheet_ev)
	case "$EV" in
	UP | KEY:k) INSP_OFF=$((INSP_OFF - 1)) ;;
	DOWN | KEY:j) INSP_OFF=$((INSP_OFF + 1)) ;;
	PGUP) INSP_OFF=$((INSP_OFF - 8)) ;;
	PGDN) INSP_OFF=$((INSP_OFF + 8)) ;;
	HOME | KEY:g) INSP_OFF=0 ;;
	END | KEY:G) INSP_OFF=1000000 ;;
	ESC | KEY:q | KEY:b | KEY:I)
		INSP=0
		INSP_OFF=0
		;;
	KEY:Q | CTRLC)
		host_exit quit
		return 1
		;;
	EOF) return 1 ;;
	KEY:v)
		if sel_gi && [[ ${C_FULL[$GI]} == "$INSP_ID" ]]; then
			do_inspect
		else
			toast "container changed — Esc back to the list" "$YE"
		fi
		;;
	MOUSE:*)
		local p=${EV#MOUSE:} b=${p%%;*}
		case $b in
		64) INSP_OFF=$((INSP_OFF - 3)) ;;
		65) INSP_OFF=$((INSP_OFF + 3)) ;;
		esac
		;;
	RESIZE | NONE) ;;
	*) ;;
	esac
	((INSP_OFF < 0)) && INSP_OFF=0
	return 0
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() { # -> KK, this sheet's footer keys by priority
	case $SHEET in
	0) KK=("t|start/stop" "L|logs" "d|remove" "Space|mark" "x|clear logs" "i|run" "I|inspect") ;;
	1) KK=("i|pull" "d|remove" "c|prune" "Space|mark" "H|history") ;;
	2 | 3) KK=("i|create" "d|remove" "c|prune" "Space|mark") ;;
	4) KK=("t|up/stop" "L|logs" "d|down") ;;
	5) KK=("x|clear logs" "v|info" "S|stats") ;;
	esac
}

sheet_legend() { # -> ST_C / ST_P, the dot legend of this sheet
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
}

sheet_counts() { CNP="${COUNT} shown  ·  ${NRUN} running"; }

empty_msg() { # -> EMSG, the compact layout's empty-list line
	case $ENGINE in
	ok) if [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; else EMSG="nothing here"; fi ;;
	pending) EMSG="reading Docker state…" ;;
	missing) EMSG="docker CLI not found on PATH" ;;
	*) EMSG="engine offline — start Docker, then press r" ;;
	esac
}

on_return() { start_scan; }

cmd_label() { # cmd... -> SHOWN, the command as the user would type it
	case $1 in
	dk | dk_tty) SHOWN="docker ${*:2}" ;;
	compose_in) SHOWN="${COMPOSE_CMD:-docker compose} -p ${P_NAME[$2]} ${*:3}" ;;
	*) SHOWN="$*" ;;
	esac
}

render() { # the sheet frame, or the inspect screen while it is open
	if ((INSP)); then insp_render; else sheet_render; fi
}

header_right2() { # cols -> H2 / H2P: engine version and context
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
	# Not enough room for "engine … · context": keep the engine part alone.
	if ((${#SUBTITLE} + 5 + ${#H2P} > $1)) && [[ $ENGINE == ok ]]; then
		H2P="engine ${ENGINE_VER}"
		H2="${DI}${H2P}${R}"
	fi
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
		"               ${B}x${R} clear logs ${DI}·${R} ${B}i${R} run a new container ${DI}·${R} ${B}I${R} inspect screen"
		"               ${B}O${R} open the logs tool"
		"${A}images${R}         ${B}Enter${R} run ${DI}·${R} ${B}i${R} pull ${DI}·${R} ${B}d${R} remove"
		"               ${B}H${R} layer history"
		"${A}volumes${R}        ${B}i${R} create ${DI}·${R} ${B}d${R} remove"
		"${A}networks${R}       ${B}i${R} create ${DI}·${R} ${B}d${R} remove"
		"${A}compose${R}        ${B}t${R} up/stop ${DI}·${R} ${B}R${R} restart ${DI}·${R} ${B}L${R} logs"
		"               ${B}p${R} pull ${DI}·${R} ${B}v${R} config ${DI}·${R} ${B}d${R} down"
		"${A}system${R}         ${B}Enter${R} prune the row ${DI}·${R} ${B}x${R} clear all logs"
		"${A}any sheet${R}      ${B}v${R} raw inspect ${DI}·${R} ${B}c${R} prune ${DI}·${R} ${B}S${R} live stats"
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

# --- Leaving the TUI (term_open, term_close, run_shown in lib/tui.sh) ----------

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
		running | restarting) quick "stopping ${nm}…" "$nm stopped" dk stop "$id" ;;
		paused) quick "stopping ${nm}…" "$nm stopped" stop_paused "$id" ;;
		*) quick "starting ${nm}…" "$nm started" dk start "$id" ;;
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
	for nm in "${names[@]}"; do printf '    %s\n' "$nm"; done | act_list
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
	# Only the download of a missing helper image is a change here.
	if [[ -n $GATE ]] && ! dk image inspect "$LOG_IMAGE" >/dev/null 2>&1; then
		gate "pull $LOG_IMAGE, which measures the logs"
		term_close
		return
	fi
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
	if confirm_yes "  Clear these logs? [y/N] " && gate "clear container logs: $scope"; then
		out=$(log_helper clear "${ids[@]}" 2>&1)
		rc=$?
		act_log "$rc" "clear container logs: $scope"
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
	page dk history --no-trunc --format 'table {{.CreatedSince}}\t{{.Size}}\t{{.CreatedBy}}' "${I_ID[$GI]}"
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
	up) quick "starting ${nm}…" "$nm is up" compose_in "$GI" up -d ;;
	stop) quick "stopping ${nm}…" "$nm stopped" compose_in "$GI" stop ;;
	restart) quick "restarting ${nm}…" "$nm restarted" compose_in "$GI" restart ;;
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
	run_tty dk_tty exec -it "${C_ID[$i]}" sh -c 'if command -v bash >/dev/null 2>&1; then exec bash; else exec sh; fi'
	TERM_NOWAIT=1 # the user left the shell; run_tty already held an error
	term_close "left ${C_NAME[$i]}"
}

dc_follow() { # container id : its new lines until Ctrl-C
	dk logs -f --tail 50 --timestamps "$1"
}

do_logs() { # L : the whole log, opened at its newest lines; f follows live
	need_engine || return
	sel_gi || return
	action_busy && return
	case $SHEET in
	0)
		term_open "Logs — ${C_NAME[$GI]}"
		DK_LOG=${C_ID[$GI]}
		PB_FOLLOW=(dc_follow "$DK_LOG")
		page_blocks dk_log_blocks end
		term_close
		;;
	4)
		[[ -n $COMPOSE_CMD ]] || {
			toast "docker compose not found" "$RE"
			return
		}
		term_open "Logs — ${P_NAME[$GI]}"
		printf '  %slast 100 lines per service, following · Ctrl-C to stop%s\n' "$DI" "$R"
		printf '  %sL on a container opens its whole log%s\n\n' "$DI" "$R"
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

run_check() { # form check of do_run (sees its locals)
	[[ -n $img ]] || {
		form_bad img "an image is needed"
		return 1
	}
}

net_check() { # form check of new_item's network page
	[[ -n $name ]] || {
		form_bad name "a network needs a name"
		return 1
	}
}

do_run() { # [image] : docker run with prompts
	need_engine || return
	action_busy && return
	local img name ports envs extra cmd mode p
	term_open "Run a container"
	form_new
	form_add img image text "${1:-}" "name[:tag] — pulled first when it is not here"
	form_add name name text "" "empty = docker picks one"
	form_add ports ports text "" "host:container, separated by spaces, e.g. 8080:80"
	form_add envs env text "" "KEY=value, separated by spaces"
	form_add extra options text "" "more docker run flags, e.g. -v data:/data"
	form_add cmd command text "" "empty = the image's own command"
	form_add mode mode pick detached "interactive opens a terminal; the container is removed on exit" "detached|interactive"
	if ! form_run "Run it" run_check; then
		term_close "run cancelled"
		return
	fi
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
	if [[ $mode == [iI]* ]]; then run_tty dk_tty "${args[@]}"; else run_shown dk "${args[@]}"; fi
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
		form_new
		form_add name name text "" "empty = generated"
		form_add drv driver text local "local, or a volume plugin"
		if ! form_run Create; then
			term_close "create cancelled"
			return
		fi
		if [[ -n $name ]]; then
			run_shown dk volume create --driver "$drv" "$name"
		else
			run_shown dk volume create --driver "$drv"
		fi
		if ((RC == 0)); then term_close "volume created" "$GR"; else term_close "volume create failed" "$RE"; fi
		;;
	3)
		term_open "Create a network"
		form_new
		form_add name name text
		form_add drv driver text bridge "bridge, overlay, macvlan, ipvlan or a plugin"
		if ! form_run Create net_check; then
			term_close "create cancelled"
			return
		fi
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
			confirm_extra "  Also remove its anonymous volumes? [y/N] " && args+=(-v)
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
	for i in "${names[@]}"; do printf '    %s\n' "$i"; done | act_list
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

handle_ev() {
	EV="${1:-$EV}"
	if ((INSP)); then
		insp_ev
		return $?
	fi
	sheet_ev
	case $? in
	0) return 0 ;;
	1) return 1 ;;
	esac
	case "$EV" in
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
	KEY:I) insp_open ;;
	KEY:S) do_stats ;;
	KEY:X) do_context ;;
	KEY:O) sheet_jump "opens the logs tool from a container" ;;
	KEY:i) new_item ;;
	KEY:d) do_remove ;;
	KEY:c) do_prune ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Non-interactive tables -------------------------------------------------
cell() { # var text width : left-aligned, cut to width (ASCII tables only)
	local _t=$2
	((${#_t} > $3)) && _t="${_t:0:$(($3 - 1))}~"
	printf -v "$1" '%-*s' "$3" "$_t"
}

cli_verb() { # verb container : (act_cli, lib/tui.sh)
	local v=$1 n=$2 i gi=-1
	docker_context
	scan_apply <<EOF
$(scan_job)
EOF
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		[[ $n == "${C_NAME[$i]}" || $n == "${C_ID[$i]}" ]] && gi=$i && break
	done
	SHEET=0
	build_list
	if ! need_engine; then
		return 1
	elif ((gi < 0)) || ! cli_sel "$gi"; then
		cli_bad "no container named \"$n\" (see --list)"
		return
	fi
	case $v:${C_STATE[$gi]} in
	start:running) cli_same "$n is already running" ;;
	start:paused) pause_key ;; # resumes it: t would stop it
	start:restarting) cli_bad "$n keeps restarting: look at its logs" ;;
	start:* | stop:running | stop:restarting | stop:paused) toggle ;;
	stop:*) cli_same "$n is not running" ;;
	restart:*) restart ;;
	kill:running | kill:paused | kill:restarting) do_kill ;;
	kill:*) cli_same "$n is not running" ;;
	remove:*) do_remove ;;
	esac
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n s
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'docker: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin docker "$@" || return "$CK_RC"
	docker_context
	scan_apply <<EOF
$(scan_job)
EOF
	if [[ $ENGINE != ok ]]; then
		if [[ $ENGINE == missing ]]; then
			ck_add unknown - "${ENGINE_ERR:-docker not found}"
		else
			ck_add crit - "${ENGINE_ERR:-the engine does not answer}"
		fi
		ck_end
		return
	fi
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		n=${C_NAME[$i]} s=${C_STATUS[$i]}
		case ${C_STATE[$i]} in
		restarting) ck_add crit "$n" "keeps restarting: $s" ;;
		dead) ck_add crit "$n" "dead: $s" ;;
		running)
			case $s in
			*"(unhealthy)"*) ck_add crit "$n" "unhealthy: $s" ;;
			*) ck_add ok "$n" "$s" ;;
			esac
			;;
		exited)
			# 0: done. 130, 137, 143: stopped by a signal, as `docker stop` does.
			case $s in
			*"(0)"* | *"(130)"* | *"(137)"* | *"(143)"*)
				if ((${#CK_ONLY[@]})); then ck_add crit "$n" "not running: $s"; else ck_add ok "$n" "$s"; fi
				;;
			*) ck_add warn "$n" "stopped with an error: $s" ;;
			esac
			;;
		*) if ((${#CK_ONLY[@]})); then ck_add crit "$n" "${C_STATE[$i]}: $s"; else ck_add ok "$n" "$s"; fi ;;
		esac
	done
	ck_end
}

print_json() { # --list --json : every sheet, nothing cut
	local i
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'docker: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	docker_context
	scan_apply <<EOF
$(scan_job)
EOF
	js_open docker
	js_val engine "$ENGINE"
	if [[ $ENGINE != ok ]]; then
		js_val error "$ENGINE_ERR"
		js_close
		return 1
	fi
	extra_apply <<EOF
$(extra_job "$NRUN")
EOF
	js_val engine_version "$ENGINE_VER" platform "$ENGINE_OS" context "$CTX" compose_version "$COMPOSE_VER"
	js_table containers
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		ports_clean "${C_PORTS[$i]}"
		js_row name "${C_NAME[$i]}" id "${C_FULL[$i]}" state "${C_STATE[$i]}" status "${C_STATUS[$i]}" \
			image "${C_IMAGE[$i]}" ports "$PC" cpu "${C_CPU[$i]:-}" memory "${C_MEM[$i]:-}" \
			project "${C_PROJ[$i]}" service "${C_SVC[$i]}" networks "${C_NETS[$i]}" mounts "${C_MNT[$i]}" \
			command "${C_CMD[$i]}"
	done
	js_table images
	for ((i = 0; i < ${#I_ID[@]}; i++)); do
		js_row repository "${I_REPO[$i]}" tag "${I_TAG[$i]}" id "${I_ID[$i]}" size "${I_SIZE[$i]}" \
			used_by# "${I_USED[$i]}" created "${I_AGE[$i]}"
	done
	js_table volumes
	for ((i = 0; i < ${#V_NAME[@]}; i++)); do
		js_row name "${V_NAME[$i]}" driver "${V_DRV[$i]}" used_by# "${V_USED[$i]}" project "${V_PROJ[$i]}"
	done
	js_table networks
	for ((i = 0; i < ${#N_NAME[@]}; i++)); do
		js_row name "${N_NAME[$i]}" driver "${N_DRV[$i]}" scope "${N_SCOPE[$i]}" used_by# "${N_USED[$i]}"
	done
	js_table compose
	for ((i = 0; i < ${#P_NAME[@]}; i++)); do
		js_row project "${P_NAME[$i]}" running# "${P_RUN[$i]}" total# "${P_TOT[$i]}" directory "${P_WDIR[$i]}"
	done
	js_table system
	for ((i = 0; i < ${#D_TYPE[@]}; i++)); do
		js_row type "${D_TYPE[$i]}" total# "${D_TOTAL[$i]:-}" active# "${D_ACTIVE[$i]:-}" size "${D_SIZE[$i]:-}" \
			reclaimable "${D_RECL[$i]:-}"
	done
	js_close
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
	detect_os
	docker_context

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
			act_cli docker "$@"
			exit $?
		fi
		printf 'docker: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
