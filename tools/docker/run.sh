#!/usr/bin/env bash
# ============================================================================
#  DOCKER MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Containers, images, volumes, networks and compose projects from one screen.
#  Sheets 01 containers  02 images  03 volumes  04 networks  05 compose
#         06 system (disk usage, prune, logins)  07 swarm (when in one)
#  Keys   ↑↓ / j k  move  ←→ / Tab / h l  sheet  Enter  main action  ? all keys
#         t start/stop  R restart  p pause / pull  K kill  d remove / down
#         e shell  w shell as  L logs  x clear logs  v raw  I details  S stats
#         y copy files  E limits  n rename / tag  C commit to an image
#         images  P push  B save  U load  T scan  H history
#         volumes f browse  B back up  U restore    networks m members
#         compose f files  e edit  U restore a file  m one service, scale
#         W events  X context  i new: container, image, volume, network
#         c prune (min. age)  Space mark  a all  r refresh  / find  ? help  s set
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click = select · again = Enter · wheel = scroll · click a tab = switch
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
PT_LIB="${SCRIPT_DIR}/../../lib/ports.sh"
# shellcheck source=../../lib/ports.sh
[[ -r $PT_LIB ]] && . "$PT_LIB"
DT_LIB="${SCRIPT_DIR}/../../lib/dates.sh"
# shellcheck source=../../lib/dates.sh
[[ -r $DT_LIB ]] && . "$DT_LIB"
WF_LIB="${SCRIPT_DIR}/../../lib/files.sh"
# shellcheck source=../../lib/files.sh
[[ -r $WF_LIB ]] && . "$WF_LIB"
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
F_C='{{.ID}}|{{.Names}}|{{.State}}|{{.Image}}|{{.Status}}|{{.Ports}}|{{.Label "com.docker.compose.project"}}|{{.Label "com.docker.compose.project.working_dir"}}|{{.Label "com.docker.compose.project.config_files"}}|{{.Label "com.docker.compose.service"}}|{{.RunningFor}}|{{.Networks}}|{{.Mounts}}|{{.Label "com.docker.compose.project.environment_file"}}|{{.Command}}'
F_I='{{.ID}}|{{.Repository}}|{{.Tag}}|{{.Size}}|{{.CreatedSince}}'
F_V='{{.Name}}|{{.Driver}}|{{.Mountpoint}}|{{.Label "com.docker.compose.project"}}'
F_N='{{.ID}}|{{.Name}}|{{.Driver}}|{{.Scope}}|{{.Internal}}'
F_D='{{.Type}}|{{.TotalCount}}|{{.Active}}|{{.Size}}|{{.Reclaimable}}'
F_S='{{.ID}}|{{.CPUPerc}}|{{.MemUsage}}|{{.MemPerc}}|{{.NetIO}}|{{.BlockIO}}|{{.PIDs}}'
# One inspect call for the selected container (the background inspect job):
# header lines H/S/C/G/L, one J per kept health probe, oldest first (its output
# as a JSON string: one line whatever it printed), (the last field of S and C takes the rest, so a "|"
# in an error or a workdir cannot shift the others), N entrypoint and D cmd
# as rest-of-line, then E env and B labels (also rest-of-line: values may
# hold "|"), M mounts (source last), T tmpfs mounts, W networks and P
# published ports, one per line.
F_X='{{printf "H|%s|%s|%s|%s|%s|%s|%s|%s|%s\n" .Id .Created .Image .Driver .Platform .RestartCount .SizeRw .SizeRootFs .Name}}{{printf "S|%s|%s|%s|%s|%v|%s|%s\n" .State.Status .State.StartedAt .State.FinishedAt .State.ExitCode .State.OOMKilled .State.Pid .State.Error}}{{printf "C|%s|%s|%s\n" .Config.User .Config.Hostname .Config.WorkingDir}}{{printf "N|"}}{{range $i,$e := .Config.Entrypoint}}{{if $i}} {{end}}{{$e}}{{end}}{{printf "\n"}}{{printf "D|"}}{{range $i,$e := .Config.Cmd}}{{if $i}} {{end}}{{$e}}{{end}}{{printf "\n"}}{{printf "G|%s|%s|%s|%s|%v|%s|%s|%s|%s|%s\n" .HostConfig.Memory .HostConfig.NanoCpus .HostConfig.RestartPolicy.Name .HostConfig.RestartPolicy.MaximumRetryCount .HostConfig.Privileged .HostConfig.NetworkMode .HostConfig.LogConfig.Type .HostConfig.PidMode .HostConfig.IpcMode .HostConfig.CpuShares}}{{with index .State "Health"}}{{printf "L|%s|%v\n" .Status .FailingStreak}}{{range .Log}}{{printf "J|%v|" .ExitCode}}{{json .Output}}{{printf "\n"}}{{end}}{{end}}{{range .Config.Env}}{{printf "E|%s\n" .}}{{end}}{{range $k,$v := .Config.Labels}}{{printf "B|%s=%s\n" $k $v}}{{end}}{{range .Mounts}}{{printf "M|%s|%s|" .Type .Destination}}{{with index . "Mode"}}{{.}}{{end}}{{printf "|"}}{{with index . "RW"}}{{.}}{{end}}{{printf "|"}}{{with index . "Name"}}{{.}}{{end}}{{printf "|%s\n" .Source}}{{end}}{{with index .HostConfig "Tmpfs"}}{{range $d,$o := .}}{{printf "T|%s|%s\n" $d $o}}{{end}}{{end}}{{range $n,$w := .NetworkSettings.Networks}}{{printf "W|%s|" $n}}{{with index $w "IPAddress"}}{{.}}{{end}}{{printf "|"}}{{with index $w "IPv6Address"}}{{.}}{{end}}{{printf "|"}}{{with index $w "MacAddress"}}{{.}}{{end}}{{printf "|"}}{{with index $w "Aliases"}}{{range $i,$a := .}}{{if $i}},{{end}}{{$a}}{{end}}{{end}}{{printf "\n"}}{{end}}{{range $p,$bs := .HostConfig.PortBindings}}{{range $bs}}{{printf "P|%s|%s|%s\n" $p .HostIp .HostPort}}{{end}}{{end}}'

# --- State ------------------------------------------------------------------
SHEETS=6 # 0 containers  1 images  2 volumes  3 networks  4 compose  5 system  6 swarm (only in one)
SHEET=0
SEL_MEM=(0 0 0 0 0 0 0) # each sheet keeps its own selection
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
SHEET_FULL=(CONTAINERS IMAGES VOLUMES NETWORKS COMPOSE SYSTEM SWARM)
SHEET_ABBR=(CTRS IMGS VOLS NETS COMP SYS SWM)
SHEET_COUNTED=(1 1 1 1 1 0 1)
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
CNT=(0 0 0 0 0 0 0)

C_ID=() C_FULL=() C_NAME=() C_STATE=() C_IMAGE=() C_STATUS=() C_PORTS=()
C_PROJ=() C_WDIR=() C_CFG=() C_ENVF=() C_SVC=() C_AGE=() C_NETS=() C_MNT=() C_CMD=()
C_CPU=() C_MEM=() C_MEMP=() C_NETIO=() C_BLK=() C_PIDS=()
C_EV=()    # "2x exited, last code 1 · 1x out of memory", from the engine's events
EV_SPAN="" # the time those events cover
C_HLTH=()  # healthy | unhealthy | starting | "" (no health check, or not running)
HAS_HLTH=0 # some container has a health check: the list shows the column
# CPU / memory % per refresh, kept across scans by full container id (the
# detail pane's sparklines): "v1 v2 …", oldest first, at most HS_KEEP values.
HS_ID=() HS_CPU=() HS_MEM=()
HS_KEEP=24
I_ID=() I_REPO=() I_TAG=() I_SIZE=() I_AGE=() I_USED=() I_USERS=()
V_NAME=() V_DRV=() V_MP=() V_PROJ=() V_USED=() V_USERS=()
N_ID=() N_NAME=() N_DRV=() N_SCOPE=() N_INT=() N_USED=() N_USERS=()
P_NAME=() P_WDIR=() P_CFG=() P_ENVF=() P_RUN=() P_TOT=() P_SVCS=()
D_TYPE=(Images Containers "Local Volumes" "Build Cache")
D_TOTAL=() D_ACTIVE=() D_SIZE=() D_RECL=()
REG_NAME=() REG_KIND=() REG_STORE="" # registry logins: names and where the password is kept
SWARM=0 SW_ERR=""                     # 1: this node is in a swarm
SV_ID=() SV_NAME=() SV_MODE=() SV_RUN=() SV_WANT=() SV_IMG=() SV_PORTS=()
ND_ID=() ND_HOST=() ND_ST=() ND_AV=() ND_MGR=() ND_VER=() ND_SELF=()
TK_NAME=() TK_NODE=() TK_WANT=() TK_ST=() TK_ERR=()

# Per-container inspect cache, parallel to C_* (filled by the background
# inspect job for the selected container only; every scan clears it).
# X_ID[i] is the full id the row belongs to ("" = not fetched; fetched but
# unreadable leaves X_CREATED empty). List values (env, labels, mounts,
# networks, ports) are US-joined display strings.
US=$'\037'
X_ID=() X_CREATED=() X_IMGID=() X_DRIVER=() X_PLATFORM=() X_RSTART=()
X_SRW=() X_SROOT=() X_STATUS=() X_STARTED=() X_FINISHED=() X_EXIT=()
X_ERR=() X_OOM=() X_PID=() X_HEALTH=() X_FAILS=() X_PROBE=() X_USER=() X_HOST=()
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

# Phase 2: D|… per `system df` row, S|… per running container's stats, K|… and V|…
# the counted events, L|… the registry logins, W| Q| T| Y| the swarm.
extra_job() { # running-container count, in-a-swarm (1/0)
	local o
	job_dir || return 0
	o="$JD/x"
	prog_total 2
	dk system df --format "$F_D" >"$o.d" 2>/dev/null &
	if ((${1:-0} > 0)); then
		dk stats --no-stream --no-trunc --format "$F_S" >"$o.s" 2>/dev/null &
	fi
	ev_count >"$o.v" &
	reg_list >"$o.l" 2>/dev/null &
	((${2:-0})) && swarm_scan "$o" >"$o.w" &
	wait
	emit D "$o.d"
	emit S "$o.s"
	cat -- "$o.v" "$o.l"
	((${2:-0})) && cat -- "$o.w"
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
	local tag a b c d e f g h i j k l m v n got=0
	C_ID=() C_FULL=() C_NAME=() C_STATE=() C_IMAGE=() C_STATUS=() C_PORTS=()
	C_PROJ=() C_WDIR=() C_CFG=() C_ENVF=() C_SVC=() C_AGE=() C_NETS=() C_MNT=() C_CMD=()
	X_ID=() X_CREATED=() X_IMGID=() X_DRIVER=() X_PLATFORM=() X_RSTART=()
	X_SRW=() X_SROOT=() X_STATUS=() X_STARTED=() X_FINISHED=() X_EXIT=()
	X_ERR=() X_OOM=() X_PID=() X_HEALTH=() X_FAILS=() X_PROBE=() X_USER=() X_HOST=()
	X_WDIR=() X_ENTRY=() X_CMD=() X_MEMLIM=() X_NANO=() X_RESTART=()
	X_RESTARTN=() X_PRIV=() X_NETMODE=() X_LOGDRV=() X_PIDMODE=() X_IPCMODE=()
	X_SHARES=() X_ENV=() X_ENVN=() X_LABS=() X_LABN=() X_MNTS=() X_NETS=()
	X_IP=() X_PORTS=()
	I_ID=() I_REPO=() I_TAG=() I_SIZE=() I_AGE=()
	V_NAME=() V_DRV=() V_MP=() V_PROJ=()
	N_ID=() N_NAME=() N_DRV=() N_SCOPE=() N_INT=()
	ENGINE=ok ENGINE_ERR=""
	while IFS='|' read -r tag a b c d e f g h i j k l m v n; do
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
			C_ENVF+=("$v")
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

health_of() { # the status text of `docker ps` -> HLTH (it says the health, so no further call is needed)
	case $1 in
	*"(unhealthy)"*) HLTH=unhealthy ;;
	*"(healthy)"*) HLTH=healthy ;;
	*"(health: starting)"*) HLTH=starting ;;
	*) HLTH="" ;;
	esac
}

probe_text() { # JSON string -> PROBE, its lines joined with US; other control characters become "?" when drawn
	local s=$1 b=$'\001' h
	s=${s#\"}
	s=${s%\"}
	s=${s//$US/?}
	s=${s//$b/?}
	s=${s//\\\\/$b}
	s=${s//\\r\\n/\\n}
	s=${s//\\n/$US}
	s=${s//\\t/ }
	s=${s//\\\"/\"}
	for h in 003c:\< 003e:\> 0026:\&; do s=${s//\\u${h%%:*}/"${h#*:}"}; done
	s=${s//\\u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]/?}
	s=${s//\\[bfr]/?}
	s=${s//$b/\\}
	while [[ $s == *"$US" ]]; do s=${s%"$US"}; done
	PROBE=$s
}

# Usage counts and compose projects, computed from the container list.
derive() {
	local i j n=${#C_ID[@]} cnt names ref k
	NRUN=0
	C_CPU=() C_MEM=() C_MEMP=() C_NETIO=() C_BLK=() C_PIDS=()
	C_HLTH=() HAS_HLTH=0 C_EV=() EV_SPAN=""
	SWARM=0
	for ((i = 0; i < ${#N_SCOPE[@]}; i++)); do [[ ${N_SCOPE[$i]} == swarm ]] && SWARM=1; done
	SHEETS=$((6 + SWARM))
	((SHEET < SHEETS)) || SHEET=5 SEL=0 OFF=0
	for ((i = 0; i < n; i++)); do
		[[ ${C_STATE[$i]} == running ]] && NRUN=$((NRUN + 1))
		C_CPU[i]="" C_MEM[i]="" C_MEMP[i]="" C_NETIO[i]="" C_BLK[i]="" C_PIDS[i]="" C_EV[i]=""
		X_ID[i]="" X_CREATED[i]="" X_IMGID[i]="" X_DRIVER[i]="" X_PLATFORM[i]="" X_RSTART[i]=""
		X_SRW[i]="" X_SROOT[i]="" X_STATUS[i]="" X_STARTED[i]="" X_FINISHED[i]="" X_EXIT[i]=""
		X_ERR[i]="" X_OOM[i]="" X_PID[i]="" X_HEALTH[i]="" X_FAILS[i]="" X_PROBE[i]="" C_HLTH[i]="" X_USER[i]="" X_HOST[i]=""
		X_WDIR[i]="" X_ENTRY[i]="" X_CMD[i]="" X_MEMLIM[i]="" X_NANO[i]="" X_RESTART[i]=""
		X_RESTARTN[i]="" X_PRIV[i]="" X_NETMODE[i]="" X_LOGDRV[i]="" X_PIDMODE[i]="" X_IPCMODE[i]=""
		X_SHARES[i]="" X_ENV[i]="" X_ENVN[i]=0 X_LABS[i]="" X_LABN[i]=0 X_MNTS[i]="" X_NETS[i]=""
		X_IP[i]="" X_PORTS[i]=""
		health_of "${C_STATUS[$i]}"
		C_HLTH[i]=$HLTH
		[[ -n $HLTH ]] && HAS_HLTH=1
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

	P_NAME=() P_WDIR=() P_CFG=() P_ENVF=() P_RUN=() P_TOT=() P_SVCS=()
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
			P_ENVF+=("${C_ENVF[$j]:-}")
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
	REG_NAME=() REG_KIND=() REG_STORE="" SW_ERR=""
	SV_ID=() SV_NAME=() SV_MODE=() SV_RUN=() SV_WANT=() SV_IMG=() SV_PORTS=()
	ND_ID=() ND_HOST=() ND_ST=() ND_AV=() ND_MGR=() ND_VER=() ND_SELF=()
	TK_NAME=() TK_NODE=() TK_WANT=() TK_ST=() TK_ERR=()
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
		V) # the engine keeps its newest 256 events only
			EV_SPAN="24h"
			if ((a >= 250)); then
				i=$(((c - b) / 60))
				EV_SPAN="${i} min"
				((i >= 120)) && EV_SPAN="$((i / 60))h"
			fi
			;;
		K)
			for ((i = 0; i < ${#C_FULL[@]}; i++)); do
				[[ ${C_FULL[$i]} == "$a" ]] || continue
				f=""
				((b)) && f="${b}x exited, last code ${e:-?}"
				((c)) && f+="${f:+ · }${c}x out of memory"
				((d)) && f+="${f:+ · }${d}x unhealthy"
				C_EV[i]=$f
				break
			done
			;;
		L) if [[ -n $a ]]; then REG_NAME+=("$a") REG_KIND+=("$b"); else REG_STORE=$b; fi ;;
		Y) SW_ERR=$a ;;
		W)
			SV_ID+=("$a") SV_NAME+=("$b") SV_MODE+=("$c") SV_IMG+=("$e") SV_PORTS+=("$f")
			d=${d%% *}
			i=${d%%/*} d=${d#*/}
			[[ $i =~ ^[0-9]{1,9}$ ]] || i=0
			[[ $d =~ ^[0-9]{1,9}$ ]] || d=0
			SV_RUN+=("$i") SV_WANT+=("$d")
			;;
		Q)
			ND_ID+=("$a") ND_HOST+=("$b") ND_ST+=("$c") ND_AV+=("$d") ND_MGR+=("$e") ND_VER+=("$f")
			[[ $g == true ]] && ND_SELF+=(1) || ND_SELF+=("")
			;;
		T)
			a=${a##*[ _\\]}
			TK_NAME+=("$a") TK_NODE+=("$b") TK_WANT+=("$c") TK_ST+=("$d") TK_ERR+=("$e")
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
			X_ERR[idx]="" X_OOM[idx]="" X_PID[idx]="" X_HEALTH[idx]="" X_FAILS[idx]="" X_PROBE[idx]=""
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
			IFS='|' read -r _ a b <<<"$line"
			((idx >= 0)) && X_HEALTH[idx]=$a X_FAILS[idx]=$b
			;;
		J) # the newest probe comes last and stays
			IFS='|' read -r _ a b <<<"$line"
			((idx >= 0)) || continue
			probe_text "$b"
			X_PROBE[idx]="exit $a$US$PROBE"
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
	bg_start extra_job "$NRUN" "$SWARM" || {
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
	0)
		COLH=(NAME STATE CPU)
		((HAS_HLTH)) && COLH+=(HEALTH:9)
		COLH+=(IMAGE:28 PORTS:26 STATUS:24)
		;;
	1)
		COLH=(IMAGE STATE SIZE)
		((${#VS_ID[@]})) && COLH+=("CRIT/HIGH:9:r")
		COLH+=(CREATED:14 "USED BY:28")
		;;
	2) COLH=(VOLUME STATE DRIVER "USED BY:28" PROJECT:20) ;;
	3) COLH=(NETWORK STATE DRIVER "USED BY:28" SCOPE:6) ;;
	4) COLH=(PROJECT STATE UP FOLDER:48) ;;
	5) COLH=(TYPE RECLAIM SIZE ACTIVE:9:r) ;;
	6) COLH=(NAME STATE UP "IMAGE / ENGINE:36" "PORTS / TAKES:24") ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1
	case $SHEET in
	0)
		ports_clean "${C_PORTS[i]}"
		ROWC=()
		((HAS_HLTH)) && ROWC+=("${C_HLTH[i]:-}")
		ROWC+=("${C_IMAGE[i]}" "${PC//0.0.0.0:/}" "${C_STATUS[i]}")
		;;
	1)
		ROWC=()
		if ((${#VS_ID[@]})); then vs_of "${I_ID[i]}" && ROWC+=("${VS_CNT[VS]}") || ROWC+=(""); fi
		ROWC+=("${I_AGE[i]}" "${I_USERS[i]//,/, }")
		;;
	2) ROWC=("${V_USERS[i]//,/, }" "${V_PROJ[i]}") ;;
	3) ROWC=("${N_USERS[i]//,/, }" "${N_SCOPE[i]}") ;;
	4) ROWC=("${P_WDIR[i]}") ;;
	5) [[ -n ${D_TOTAL[i]:-} ]] && ROWC=("${D_ACTIVE[i]:-0}/${D_TOTAL[i]}") ;;
	6)
		if ((i < ${#SV_ID[@]})); then
			ROWC=("${SV_IMG[i]}" "${SV_PORTS[i]//\*:/}")
		else
			i=$((i - ${#SV_ID[@]}))
			ROWC=("${ND_VER[i]}" "${ND_AV[i]}")
		fi
		;;
	esac
}

sort_key() { # column index : health sorts by need, not by letter
	case ${COLH[$1 - 1]%%:*} in
	HEALTH) ;;
	CRIT/HIGH) # critical ones first, then high ones
		[[ $SKEY =~ ^([0-9]+)/([0-9]+)$ ]] && SKEY=$((BASH_REMATCH[1] * 100000 + BASH_REMATCH[2]))
		return 0
		;;
	*) return 0 ;;
	esac
	case $SKEY in unhealthy) SKEY=1 ;; starting) SKEY=2 ;; healthy) SKEY=3 ;; esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0 NHEAD=0 HEAD_AT=-1
	local i n aux st code nm nocase=0
	CNT=("${#C_ID[@]}" "${#I_ID[@]}" "${#V_NAME[@]}" "${#N_NAME[@]}" "${#P_NAME[@]}" "$((${#D_TYPE[@]} + 3))" "$((${#SV_ID[@]} + ${#ND_ID[@]}))")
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
				[[ ${C_HLTH[$i]:-} == unhealthy ]] && SC=r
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
			st=none code=d
			((${#REG_NAME[@]})) && st="${#REG_NAME[@]} saved" code=g
			((EXTRA_PENDING)) && st="…" code=d
			add_row "$((n + 2))" "Registry logins" "$st" "$code" "" "registry logins login logout ${REG_NAME[*]-}"
			;;
		6)
			n=${#SV_ID[@]}
			add_head SERVICES
			for ((i = 0; i < n; i++)); do
				sw_code "${SV_RUN[$i]}" "${SV_WANT[$i]}"
				st=running
				case $SC in r) st=down ;; y) st=partial ;; d) st=off ;; esac
				add_row "$i" "${SV_NAME[$i]}" "$st" "$SC" "${SV_RUN[$i]}/${SV_WANT[$i]}" "${SV_NAME[$i]} ${SV_IMG[$i]} ${SV_PORTS[$i]} $st"
			done
			add_head_end
			add_head NODES
			for ((i = 0; i < ${#ND_ID[@]}; i++)); do
				sw_node "$i"
				add_row "$((n + i))" "${ND_HOST[$i]}" "${ND_ST[$i]}" "$SC" "${ND_MGR[$i]:-worker}" "${ND_HOST[$i]} ${ND_ID[$i]} ${ND_MGR[$i]} ${ND_ST[$i]}"
			done
			add_head_end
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
		sel_skip 1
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
# One fixed build, for every platform it comes for: it sees volumes and logs, so a
# tag that somebody can move is not enough.
LOG_IMAGE=${DOCKER_TOOL_HELPER_IMAGE:-alpine:3.22@sha256:49340b346798875b5592e5d420241f2f9cfba5f47e62ebb1446a1b34734e898f}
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
	local ro=:ro
	[[ $1 == clear ]] && ro=""
	dk run --rm --network none --log-driver none \
		-v "$LOG_ROOT/containers:/c$ro" "$LOG_IMAGE" sh -c "$LOG_SH" sh "$@"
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
		((GI == ${#D_TYPE[@]} + 2)) && PRIM="log in / out"
		;;
	6) if ((GI < ${#SV_ID[@]})); then PRIM=tasks; else PRIM=inspect; fi ;;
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
	local -a what=(containers images volumes networks "compose projects" "rows" "services")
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
	6)
		if ((EXTRA_PENDING)); then DL+=("${DI}reading the swarm…${R}"); elif [[ -n $SW_ERR ]]; then dl_wrap "$YE" "$SW_ERR"; fi
		;;
	esac
}

jump_to() { # container index -> JT : the logs tool (search, error counts, saved searches)
	JT="" JQ=""
	((SHEET == 0)) && JT=logs JQ=${C_NAME[$1]}
	return 0
}

det_container() {
	local i=$1 st=${C_STATE[$1]} p s n
	det_head "${C_NAME[$i]}"
	det_field image "${C_IMAGE[$i]}"
	det_field id "${C_ID[$i]}"
	ctr_code "$st"
	[[ ${C_HLTH[$i]:-} == unhealthy ]] && SC=r
	det_state "$SC" "$st"
	det_field status "${C_STATUS[$i]}"
	# Inspect-derived state (only once the background fetch landed).
	if [[ ${X_ID[$i]:-} == "${C_FULL[$i]}" && -n ${X_CREATED[$i]:-} ]]; then
		if [[ -n ${X_HEALTH[$i]} ]]; then
			s=${X_HEALTH[$i]}
			[[ ${X_FAILS[$i]:-0} != 0 ]] && s+=" · ${X_FAILS[$i]} failed in a row"
			det_field health "$s"
			[[ -n ${X_PROBE[$i]:-} ]] && det_list probe "${X_PROBE[$i]}" "$US"
		fi
		[[ ${X_RSTART[$i]:-} =~ ^[0-9]+$ && ${X_RSTART[$i]} != 0 ]] && det_field restarts "${X_RSTART[$i]}"
		[[ ${X_EXIT[$i]:-} =~ ^[0-9]+$ && ${X_EXIT[$i]} != 0 ]] && det_field exit "${X_EXIT[$i]}"
		[[ ${X_OOM[$i]:-} == true ]] && det_field oom "killed"
		[[ -n ${X_ERR[$i]} ]] && det_field error "${X_ERR[$i]}"
	fi
	[[ -n ${C_EV[$i]:-} ]] && det_field events "${C_EV[$i]} (last $EV_SPAN)"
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
		dl_keys "t|stop" "R|restart" "p|pause" "L|logs" "x|clear logs" "y|copy files" "w|shell as" "E|limits" "m|networks" "W|events" "n|rename" "C|commit" "I|inspect" "v|raw JSON" "K|kill" "d|remove" "Space|mark" "O|open logs tool"
		;;
	paused)
		dl_cta y paused "resume"
		dl_keys "t|stop" "L|logs" "x|clear logs" "y|copy files" "E|limits" "m|networks" "W|events" "n|rename" "C|commit" "I|inspect" "v|raw JSON" "K|kill" "d|remove" "Space|mark" "O|open logs tool"
		;;
	*)
		dl_cta d "$st" "start"
		dl_keys "L|logs" "x|clear logs" "y|copy files" "E|limits" "m|networks" "W|events" "n|rename" "C|commit" "I|inspect" "v|raw JSON" "d|remove" "Space|mark" "O|open logs tool"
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
	vs_of "${I_ID[$i]}" && det_long scan "${VS_TXT[$VS]}"
	det_image_sizes "$i"
	cta_mark
	dl_cta "$code" "$st" "run a container"
	dl_keys "i|pull" "n|name it" "P|push" "B|save to a file" "U|load a file" "T|scan" "H|history" "v|inspect" "d|remove" "c|prune" "Space|mark"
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
	dl_keys "f|browse" "B|back up" "U|restore" "i|create" "d|remove" "c|prune" "Space|mark"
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
	host | none) dl_keys "i|create" "c|prune" ;;
	bridge) dl_keys "m|members" "i|create" "c|prune" ;;
	*) dl_keys "m|members" "i|create" "d|remove" "c|prune" "Space|mark" ;;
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
		dl_keys "t|stop" "R|restart" "m|one service, scale" "f|files" "e|edit" "U|restore a file" "p|pull" "v|config" "d|down"
	else
		dl_cta d stopped "up -d"
		dl_keys "L|logs" "m|one service" "f|files" "e|edit" "U|restore a file" "p|pull" "v|config" "d|down"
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
		dl_wrap "$TX" "The log files Docker keeps for every container (json-file and local drivers). Sizes are measured on demand by a short-lived helper container, then you confirm before anything is emptied."
		act="measure + clear"
	elif ((i == n + 2)); then
		det_head "Registry logins"
		dl_wrap "$TX" "The registries this account has a saved login for. The passwords are never read."
		act=""
		for ((p = 0; p < ${#REG_NAME[@]}; p++)); do act+="${act:+$US}${REG_NAME[$p]} · ${REG_KIND[$p]}"; done
		det_list saved "$act" "$US"
		cta_mark
		rp=d
		((${#REG_NAME[@]})) && rp=g
		dl_cta "$rp" "${#REG_NAME[@]} saved" "log in or out"
		return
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
	6) det_swarm "$GI" ;;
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
	if [[ -n ${X_HEALTH[$i]} ]]; then
		insp_f health "${X_HEALTH[$i]}"
		insp_f "failed probes" "${X_FAILS[$i]:-?} in a row"
	fi
	[[ -n ${X_PID[$i]} && ${X_PID[$i]} != 0 ]] && insp_f pid "${X_PID[$i]}"
	insp_f restarts "${X_RSTART[$i]:--}"
	[[ -n ${X_ERR[$i]} ]] && insp_f error "${X_ERR[$i]}"
	if [[ -n ${X_PROBE[$i]:-} ]]; then
		insp_head "LAST HEALTH PROBE"
		insp_us_list "${X_PROBE[$i]}"
	fi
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
	0) KK=("t|start/stop" "L|logs" "d|remove" "Space|mark" "x|clear logs" "i|run" "I|inspect" "W|events" "y|copy") ;;
	1) KK=("i|pull" "d|remove" "P|push" "n|name" "B|save" "U|load" "T|scan" "c|prune" "Space|mark" "H|history") ;;
	2) KK=("f|browse" "B|back up" "U|restore" "i|create" "d|remove" "c|prune" "Space|mark") ;;
	3) KK=("m|members" "i|create" "d|remove" "c|prune" "Space|mark") ;;
	4) KK=("t|up/stop" "e|edit" "f|files" "m|service" "L|logs" "d|down") ;;
	6) KK=("m|scale" "U|roll back" "L|logs" "v|raw") ;;
	5) KK=("x|clear logs" "v|info" "S|stats") ;;
	esac
}

sheet_legend() { # -> ST_C / ST_P, the dot legend of this sheet
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} running  ${R}${YE}●${R}${DI} paused  ${R}${DI}○ stopped${R}"
		ST_P="  ● running  ● paused  ○ stopped"
		if ((HAS_HLTH)); then
			ST_C+="  ${RE}●${R}${DI} unhealthy${R}"
			ST_P+="  ● unhealthy"
		fi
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
	6)
		ST_C="  ${GR}●${R}${DI} running  ${R}${YE}●${R}${DI} partly  ${R}${RE}●${R}${DI} down  ${R}${DI}○ off${R}"
		ST_P="  ● running  ● partly  ● down  ○ off"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} in use  ${R}${DI}○ unused${R}"
		ST_P="  ● in use  ○ unused"
		;;
	esac
}

sheet_counts() { CNP="$((COUNT - NHEAD)) shown  ·  ${NRUN} running"; }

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
	vol_tar) SHOWN="docker run --rm (volume $2, read only) tar -czf - . > $3" ;;
	vol_untar) SHOWN="docker run --rm (volume $2) tar -xzf - < $3" ;;
	reg_login) SHOWN="docker login $2 --username $3 --password-stdin" ;;
	reg_logout) SHOWN="docker logout $2" ;;
	vs_run) SHOWN="$2 $([[ $2 == trivy ]] && echo "image $3" || echo "docker:$3")" ;;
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
		"               ${B}w${R} shell as a user ${DI}·${R} ${B}y${R} copy files ${DI}·${R} ${B}E${R} limits ${DI}·${R} ${B}m${R} networks"
		"               ${B}n${R} rename ${DI}·${R} ${B}C${R} make an image of it ${DI}·${R} ${B}O${R} logs tool"
		"${A}images${R}         ${B}Enter${R} run ${DI}·${R} ${B}i${R} pull ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}H${R} history"
		"               ${B}n${R} name it ${DI}·${R} ${B}P${R} push ${DI}·${R} ${B}B${R} save ${DI}·${R} ${B}U${R} load ${DI}·${R} ${B}T${R} scan"
		"${A}volumes${R}        ${B}f${R} browse ${DI}·${R} ${B}B${R} back up ${DI}·${R} ${B}U${R} restore ${DI}·${R} ${B}i${R} create ${DI}·${R} ${B}d${R} remove"
		"${A}networks${R}       ${B}m${R} connect / disconnect ${DI}·${R} ${B}i${R} create ${DI}·${R} ${B}d${R} remove"
		"${A}compose${R}        ${B}t${R} up/stop ${DI}·${R} ${B}R${R} restart ${DI}·${R} ${B}L${R} logs ${DI}·${R} ${B}p${R} pull ${DI}·${R} ${B}d${R} down"
		"               ${B}m${R} one service, scale ${DI}·${R} ${B}f${R} files ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}U${R} restore a file"
		"${A}system${R}         ${B}Enter${R} prune, registry logins ${DI}·${R} ${B}x${R} clear all logs"
		"${A}swarm${R}          ${B}m${R} scale ${DI}·${R} ${B}U${R} roll back ${DI}·${R} ${B}L${R} logs (sheet 7, when in one)"
		"${A}any sheet${R}      ${B}v${R} raw inspect ${DI}·${R} ${B}c${R} prune ${DI}·${R} ${B}S${R} stats ${DI}·${R} ${B}W${R} events"
		"               ${B}X${R} switch docker context"
		"${A}bulk${R}           ${B}Space${R} mark ${DI}·${R} ${B}a${R} all/none ${DI}·${R} ${B}Esc${R} clear marks"
		"               ${B}d t R K x${R} act on every marked row"
		"${A}prune${R}          asks for a minimum age (12h, 7d), lists what goes"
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

# --- Compose files ----------------------------------------------------------------
# Where a project's files are is read from the labels of its containers, and
# anybody who can start a container writes those. So no compose command runs
# before the file it uses was on the screen, and a folder without the named files
# is never searched for another one.
CF=() EF=()          # the compose files and env files of a project that are here
CF_GONE="" EF_GONE="" # those its labels name that are not
CF_SEEN=$US          # "project|checksum" of what was shown and agreed to in this session
CF_BACKUPS="${SCRIPT_DIR}/backups"

compose_files() { # project index -> CF EF CF_GONE EF_GONE
	local s=${P_CFG[$1]//\\//} f
	CF=() EF=() CF_GONE="" EF_GONE=""
	while [[ -n $s ]]; do
		f=${s%%,*}
		if [[ $f == "$s" ]]; then s=""; else s=${s#*,}; fi
		[[ -n $f ]] || continue
		if [[ -f $f ]]; then CF+=("$f"); else CF_GONE+="${CF_GONE:+, }$f"; fi
	done
	s=${P_ENVF[$1]:-}
	s=${s//\\//}
	while [[ -n $s ]]; do
		f=${s%%,*}
		if [[ $f == "$s" ]]; then s=""; else s=${s#*,}; fi
		[[ -n $f ]] || continue
		if [[ -f $f ]]; then EF+=("$f"); else EF_GONE+="${EF_GONE:+, }$f"; fi
	done
	return 0
}

compose_in() { # project-index cmd... (compose args)
	local i=$1 dir f
	shift
	local -a ca=(-p "${P_NAME[$i]}")
	compose_files "$i"
	dir=${P_WDIR[$i]//\\//}
	if ((${#CF[@]})) && [[ -z $CF_GONE && -d $dir ]]; then
		ca+=(--project-directory "$dir")
		for f in "${CF[@]}"; do ca+=(-f "$f"); done
		for f in ${EF[@]+"${EF[@]}"}; do ca+=(--env-file "$f"); done
	else
		dir=/ # by its name alone: no file of another project may be picked up
	fi
	(
		cd -- "$dir" 2>/dev/null || exit 1
		dkc "${ca[@]}" "$@"
	)
}

# What may be shown of a file: in env files only the names; in YAML every value
# under environment / args, of a key in capitals, and of a key that sounds like a
# secret. ${NAME} alone tells nothing and stays. Rather too much hidden than too little.
CF_AWK='
function keep(v) {
	sub(/[ \t]+$/, "", v)
	return v == "" || v ~ /^["\047]?[$][{]?[A-Za-z_][A-Za-z0-9_]*[}]?["\047]?$/ || v ~ /^[&*][A-Za-z0-9_.-]+$/
}
{ sub(/\r$/, "") }
kind == "env" {
	if (q != "") { if (index($0, q)) q = ""; print "***"; next }
	if ($0 ~ /^[ \t]*$/) { print; next }
	if (match($0, /^[ \t]*#?[ \t]*(export[ \t]+)?[A-Za-z_][A-Za-z0-9_.-]*[ \t]*[=:]/)) {
		k = substr($0, 1, RLENGTH); v = substr($0, RLENGTH + 1)
		t = v; sub(/^[ \t]+/, "", t)
		c = substr(t, 1, 1)
		if ((c == "\"" || c == "\047") && !index(substr(t, 2), c) && k !~ /#/) q = c
		print k (keep(v) ? v : "***")
	} else print ($0 ~ /^[ \t]*#/ ? $0 : "***")
	next
}
{
	match($0, /^[ \t]*/); n = RLENGTH; t = substr($0, n + 1)
	if (t == "") { print; next }
	if (blk != "") {
		if (n > blk + 0) { print substr($0, 1, n) "***"; next }
		blk = ""
	}
	if (env != "" && !(n > env + 0 || (n == env + 0 && t ~ /^(-|#)/))) env = ""
	pre = substr($0, 1, n); at = n; note = 0
	if (t ~ /^#/) { match(t, /^#[# \t]*/); pre = pre substr(t, 1, RLENGTH); t = substr(t, RLENGTH + 1); note = 1 }
	while (match(t, /^-[ \t]+/)) { pre = pre substr(t, 1, RLENGTH); at = at + RLENGTH; t = substr(t, RLENGTH + 1) }
	if (match(t, /^("[^"]*"|\047[^\047]*\047|[^] \t"\047{}[#:=][^ \t:=]*)[ \t]*:([ \t]+|$)/)) form = 1
	else if (match(t, /^["\047]?[A-Za-z_][A-Za-z0-9_.-]*=/)) form = 2
	else { print ((env != "" && t !~ /^[*]/) ? pre "***" : $0); next }
	k = substr(t, 1, RLENGTH); v = substr(t, RLENGTH + 1)
	name = k; gsub(/[ \t"\047:=]/, "", name); low = tolower(name)
	if (!note && form == 1 && (low == "environment" || low == "args") && env == "") {
		if (v == "" || v ~ /^[&*#]/) { env = at; print; next }
		print pre k "***"; blk = at; next
	}
	hide = env != "" || name ~ /^[A-Z][A-Z0-9_]*$/ || low ~ /pass|secret|token|api.?key|credential|private|auth|^content$/
	if (!hide || keep(v) || (low == "secrets" && v ~ /^\[/)) { print; next }
	print pre k "***"
	if (!note) blk = n
}'

cf_mask() { # env|yaml : stdin with its secrets as ***, line by line
	local l
	LC_ALL=C awk -v kind="$1" "$CF_AWK" | while IFS= read -r l || [[ -n $l ]]; do
		act_mask "$l"
		[[ $ACT_AM == "(not recorded"* ]] && ACT_AM="${l%%[! ]*}*** (the line is hidden: it may hold a secret)"
		printf '%s\n' "$ACT_AM"
	done
}

cf_kind() { # file -> CFK : is it one of the compose files, or an env file?
	local f
	CFK=env
	for f in ${CF[@]+"${CF[@]}"}; do [[ $f == "$1" ]] && CFK=yaml; done
	return 0
}

cf_text() { # file : its masked text, under its name
	cf_kind "$1"
	printf '%s\n' "--- $1"
	cf_mask "$CFK" <"$1"
	printf '\n'
}

cf_sum() { # -> CFS, the checksum of CF and EF
	CFS=""
	((${#CF[@]})) && CFS=$(cat -- "${CF[@]}" ${EF[@]+"${EF[@]}"} 2>/dev/null | cksum)
	return 0
}

cf_extra() { # -> CX : the .env file of the folder and the env_file: entries that exist, without EF
	local i=$1 f d l k
	CX=()
	d=${P_WDIR[$i]//\\//}
	while IFS= read -r l; do
		[[ -n $l && $l != *'$'* ]] || continue
		[[ $l == /* || $l == [A-Za-z]:* ]] || l="$d/${l#./}"
		[[ -f $l ]] || continue
		k=0
		for f in ${EF[@]+"${EF[@]}"} ${CX[@]+"${CX[@]}"}; do [[ $f == "$l" ]] && k=1; done
		((k)) || CX+=("$l")
	done < <(
		((${#EF[@]})) || echo .env # compose reads it by itself unless another one was named
		((${#CF[@]})) && LC_ALL=C awk '
			function out(s) { gsub(/^[ \t"\047]+|[ \t"\047\r]+$/, "", s); sub(/[ \t]+#.*/, "", s); if (s != "") print s }
			{ match($0, /^[ \t]*/); n = RLENGTH; t = substr($0, n + 1) }
			t ~ /^env_file:/ {
				sub(/^env_file:[ \t]*/, "", t)
				if (t == "" || t ~ /^#/) { on = 1; at = n; next }
				gsub(/[][]/, "", t); c = split(t, a, ","); for (i = 1; i <= c; i++) out(a[i])
				on = 0; next
			}
			on && t != "" && (n > at || (n == at && t ~ /^-/)) {
				sub(/^-[ \t]*/, "", t)
				if (t ~ /^path:/) { sub(/^path:/, "", t); out(t) } else if (t !~ /^[a-z]+:/) out(t)
				next
			}
			t != "" { on = 0 }' "${CF[@]}"
	)
	fd_sweep
	return 0
}

cf_show() { # project index : what a compose command is about to use ; 1 = the files are not here
	local f t k
	compose_files "$1"
	ctl_clean t "${P_WDIR[$1]}"
	printf '  folder : %s\n' "$t"
	if ((${#CF[@]} == 0)) || [[ -n $CF_GONE || ! -d ${P_WDIR[$1]//\\//} ]]; then
		ctl_clean t "${CF_GONE:-${P_WDIR[$1]:-its folder}}"
		printf '  %sNot on this machine: %s%s\n' "$YE" "$t" "$R"
		printf '  Compose can then only work with the containers it finds by the project name.\n\n'
		CFS=""
		return 1
	fi
	cf_sum
	if [[ $CF_SEEN == *"$US${P_NAME[$1]}|$CFS$US"* ]]; then
		for f in "${CF[@]}" ${EF[@]+"${EF[@]}"}; do
			ctl_clean t "$f"
			printf '  file   : %s\n' "$t"
		done
		printf '  %sunchanged since you saw it here · f on the list shows it again%s\n\n' "$DI" "$R"
		return 0
	fi
	printf '\n'
	for f in "${CF[@]}" ${EF[@]+"${EF[@]}"}; do cf_text "$f"; done | act_list
	cf_extra "$1"
	for f in ${CX[@]+"${CX[@]}"}; do
		k=$(LC_ALL=C grep -c '^[[:space:]]*[A-Za-z_]' "$f" 2>/dev/null)
		ctl_clean t "$f"
		printf '  %salso read: %s (%s values)%s\n' "$DI" "$t" "${k:-?}" "$R"
	done
	printf '  %sValues that may be secret are shown as ***.%s\n\n' "$DI" "$R"
	return 0
}

cf_same() { # project index : after the question: are the files still those that were shown?
	local was=$CFS
	compose_files "$1"
	cf_sum
	[[ -n $CF_GONE ]] && CFS=""
	if [[ $was != "$CFS" ]]; then
		printf '\n  %sThe files changed meanwhile: nothing was done. Look at them again.%s\n' "$YE" "$R"
		return 1
	fi
	[[ -n $CFS && $CF_SEEN != *"$US${P_NAME[$1]}|$CFS$US"* ]] && CF_SEEN+="${P_NAME[$1]}|$CFS$US"
	return 0
}

cf_ports() { # project index : the port check before a start ; 1 = the user gives up
	local out
	PW_IP=() PW_LO=() PW_HI=() PW_PR=() PW_ANY=() PC_NOTE="" PC_HIT=()
	act_status "checking the ports…"
	# The output may hold secrets of the project: it stays in this variable.
	if out=$(ut_tmo 60 compose_in "$1" config 2>/dev/null); then
		compose_ports <<<"$out"
		if ((${#PW_LO[@]})); then
			ports_held "${P_NAME[$1]}"
			ports_compare
		fi
	else
		PC_NOTE="compose could not read the project, so its ports were not checked"
	fi
	ports_ask
}

compose_go() { # project-index up|stop|restart|down : show the files, ask, run
	local i=$1 act=$2 nm=${P_NAME[$1]} q done
	local -a args=("$2")
	[[ -n $COMPOSE_CMD ]] || {
		toast "docker compose not found — install the compose plugin" "$RE"
		return
	}
	action_busy && return
	term_open "Compose $act — $nm"
	if ! cf_show "$i" && [[ $act == up ]]; then
		term_close "cannot start $nm: its compose file is not here" "$RE"
		return
	elif [[ $act == up && -n $EF_GONE ]]; then
		ctl_clean q "$EF_GONE"
		printf '  %sIts env file is gone: %s%s\n' "$RE" "$q" "$R"
		term_close "cannot start $nm: its env file is not here" "$RE"
		return
	fi
	case $act in
	up)
		args=(up -d)
		q="Create and start $nm?" done="$nm is up"
		if ! cf_ports "$i"; then
			printf '  cancelled — nothing started.\n'
			term_close "$nm not started: a port is taken" "$YE"
			return
		fi
		;;
	stop) q="Stop ${P_RUN[$i]} container(s) of $nm?" done="$nm stopped" ;;
	restart)
		printf '  Restarts the containers as they are; a change in the file needs up (m).\n\n'
		q="Restart $nm?" done="$nm restarted"
		;;
	down)
		printf '  Stops and removes the project'"'"'s containers and networks.\n\n'
		q="Take $nm down?" done="$nm is down"
		;;
	esac
	if ! confirm_yes "  $q [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "$act cancelled"
		return
	fi
	[[ $act == down ]] && confirm_yes "  Also delete its named volumes (data)? [y/N] " && args+=(-v)
	if ! cf_same "$i"; then
		term_close "the compose files changed — try again" "$YE"
		return
	fi
	printf '\n'
	if run_shown compose_in "$i" "${args[@]}"; then term_close "$done" "$GR"; else term_close "compose $act failed" "$RE"; fi
}

do_svc() { # m on a project : one service of it
	local i=$GI nm=${P_NAME[$GI]} svc act num="" list="" s j cur=0 here=1
	[[ -n $COMPOSE_CMD ]] || {
		toast "docker compose not found" "$RE"
		return
	}
	action_busy && return
	term_open "One service — $nm"
	cf_show "$i" || here=0
	act_status "reading the services…"
	# With the file all its services; without it those that have a container.
	if ((here)); then
		while IFS= read -r s; do
			s=${s%$'\r'}
			[[ $s =~ ^[A-Za-z0-9._-]+$ ]] && list+="${list:+|}$s"
		done <<<"$(ut_tmo 60 compose_in "$i" config --services 2>/dev/null)"
	fi
	if [[ -z $list ]]; then
		here=0
		for j in ${P_SVCS[$i]}; do
			s=${C_SVC[$j]}
			[[ -n $s && "|$list|" != *"|$s|"* ]] && list+="${list:+|}$s"
		done
	fi
	if [[ -z $list ]]; then
		term_close "no service of $nm could be read" "$RE"
		return
	fi
	form_new
	form_add svc service pick "" "←→ choose" "$list"
	if ((here)); then
		form_add act action pick "" "start takes over changes of the file" "start or update|restart|stop|scale"
		form_add num containers text "" "how many of this service should run"
	else
		form_add act action pick "" "starting needs the compose file" "restart|stop"
	fi
	if ! form_run "Go on" svc_check svc_live; then
		term_close "nothing changed"
		return
	fi
	local -a args=()
	for j in ${P_SVCS[$i]}; do [[ ${C_SVC[$j]} == "$svc" ]] && cur=$((cur + 1)); done
	printf '  service : %s (%s container(s) now)\n\n' "$svc" "$cur"
	case $act in
	start*) args=(up -d "$svc") s="Start or update $svc? What it depends on is started too." ;;
	restart) args=(restart "$svc") s="Restart $svc?" ;;
	stop) args=(stop "$svc") s="Stop $svc?" ;;
	scale)
		num=$((10#$num))
		args=(up -d --no-recreate --scale "$svc=$num" "$svc")
		s="Run $num container(s) of $svc?"
		((num < cur)) && printf '  %s%s container(s) are removed, with what is stored only in them.%s\n' "$YE" "$((cur - num))" "$R"
		printf '  %sHolds until the next up: to keep it, write it into the file (deploy: replicas).%s\n\n' "$DI" "$R"
		;;
	esac
	if [[ ${args[0]} == up && -n $EF_GONE ]]; then
		term_close "its env file is not here: $EF_GONE" "$RE"
		return
	elif [[ $act == start* ]] && ! cf_ports "$i"; then
		term_close "$svc not started: a port is taken" "$YE"
		return
	elif ! confirm_yes "  $s [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "nothing changed"
		return
	elif ! cf_same "$i"; then
		term_close "the compose files changed — try again" "$YE"
		return
	fi
	printf '\n'
	if run_shown compose_in "$i" "${args[@]}"; then term_close "$svc: done" "$GR"; else term_close "$svc: compose failed" "$RE"; fi
}

svc_live() { # form hook of do_svc
	if [[ $act == scale ]]; then form_off num 0; else form_off num 1; fi
}

svc_check() { # form check of do_svc
	[[ $act != scale || $num =~ ^[0-9]{1,3}$ ]] && return 0
	form_bad num "a number from 0 to 999"
	return 1
}

cf_view() { # f on a project : its files as they are written, values hidden
	local i=$GI f t
	action_busy && return
	compose_files "$i"
	cf_extra "$i"
	if ((${#CF[@]} + ${#EF[@]} + ${#CX[@]} == 0)); then
		toast "the files of ${P_NAME[$i]} are not on this machine" "$YE"
		return
	fi
	term_open "Files — ${P_NAME[$i]}"
	page cf_all
	term_close
}

cf_all() {
	local f
	for f in ${CF[@]+"${CF[@]}"} ${EF[@]+"${EF[@]}"} ${CX[@]+"${CX[@]}"}; do cf_text "$f"; done
}

cf_config() { # project index : compose's own view of the project, values hidden
	compose_in "$1" config 2>&1 | cf_mask yaml
}

cf_pick() { # project index, what for -> CFP, one of its files ; 1 = cancelled (on an open action screen)
	local i=$1 f list=""
	compose_files "$i"
	cf_extra "$i"
	CFP=""
	for f in ${CF[@]+"${CF[@]}"} ${EF[@]+"${EF[@]}"} ${CX[@]+"${CX[@]}"}; do
		[[ $f == *"|"* ]] && continue
		list+="${list:+|}$f"
	done
	if [[ -z $list ]]; then
		printf '  The files of this project are not on this machine.\n'
		return 1
	elif [[ $list != *"|"* ]]; then
		CFP=$list
	else
		form_new
		form_add CFP file pick "" "←→ choose" "$list"
		form_run "$2" || return 1
	fi
	ctl_clean f "$CFP"
	printf '  file : %s\n\n' "$f"
}

cf_check() { # project-index new-content file : compose's own check with the new text in place of the file
	local i=$1 new=$2 f=$3 dir=${P_WDIR[$1]//\\//} g t near="" rc out
	local -a ca=(-p "${P_NAME[$1]}" --project-directory "$dir")
	compose_files "$i"
	cf_kind "$f"
	t=$new
	# include: and extends: are looked up beside the file, so the copy has to be there.
	if [[ $CFK == yaml && -z $GATE ]] && near=$(mktemp "${f%/*}/.toolbox-check.XXXXXX" 2>/dev/null); then
		cat -- "$new" >"$near" && t=$near
	fi
	cp_host t "$t"
	for g in ${CF[@]+"${CF[@]}"}; do if [[ $g == "$f" ]]; then ca+=(-f "$t"); else ca+=(-f "$g"); fi; done
	for g in ${EF[@]+"${EF[@]}"}; do if [[ $g == "$f" ]]; then ca+=(--env-file "$t"); else ca+=(--env-file "$g"); fi; done
	if [[ $CFK == env && " ${EF[*]-} " != *" $f "* ]]; then
		[[ ${#EF[@]} == 0 && -f $dir/.env && $f != "$dir/.env" ]] && ca+=(--env-file "$dir/.env")
		ca+=(--env-file "$t") # also one of a service: the same format, so it is at least read once
	fi
	act_status "checking with compose…"
	out=$(cd -- "$dir" 2>/dev/null && ut_tmo 60 dkc "${ca[@]}" config -q 2>&1)
	rc=$?
	[[ -n $near ]] && rm -f -- "$near"
	if ((rc == 0)); then
		printf '  %s✔ compose accepts it%s\n' "$GR" "$R"
		return 0
	fi
	printf '  %s✖ compose does not accept it:%s\n' "$RE" "$R"
	while IFS= read -r t; do
		act_mask "$t"
		[[ -n $ACT_AM ]] && printf '    %s\n' "${ACT_AM//$near/$f}"
	done <<<"$out"
	return 1
}

cf_diff() { # old new file : the difference, values hidden
	cf_kind "$3"
	cf_mask "$CFK" <"$1" >"$BG_DIR/cf.a"
	cf_mask "$CFK" <"$2" >"$BG_DIR/cf.b"
	if cmp -s "$BG_DIR/cf.a" "$BG_DIR/cf.b"; then
		printf '\n  Only values that are not shown here change.\n\n'
	else
		wf_diff "$BG_DIR/cf.a" "$BG_DIR/cf.b"
		printf '  %sValues that may be secret are shown as ***; a change of one alone is not listed.%s\n\n' "$DI" "$R"
	fi
}

cf_put() { # project-index new-content file old-text : ask, look again, back up, write, offer up ; closes the screen
	local i=$1 new=$2 f=$3 old=$4 b=${3//\//%}
	if ! confirm_yes "  Write it? The old file is kept as a backup. [y/N] "; then
		printf '  cancelled — the file is as it was.\n'
		term_close "nothing changed"
		return
	fi
	if ! wf_get "$f" || [[ $WF_OLD != "$old" ]]; then
		printf '\n  %sSomebody else changed the file meanwhile: nothing was written.%s\n' "$YE" "$R"
		term_close "${f##*/} changed meanwhile — try again" "$YE"
		return
	fi
	WF_DIR="$CF_BACKUPS/${b//:/%}"
	printf '\n'
	if ! wf_put "$new" "$f"; then
		term_close "${f##*/} was not written" "$RE"
		return
	fi
	if [[ -n $GATE ]]; then
		term_close
		return
	fi
	printf '  %sbackup: %s · U puts it back%s\n\n' "$DI" "${WF_MADE##*/}" "$R"
	# Said yes to this very text, so it need not be shown again before the up.
	compose_files "$i"
	cf_sum
	if [[ -n $CF_GONE$EF_GONE ]] || ! confirm_yes "  Apply it now (up -d: changed services are replaced)? [y/N] "; then
		term_close "${f##*/} saved" "$GR"
	elif cf_same "$i" && cf_ports "$i" && printf '\n' && run_shown compose_in "$i" up -d; then
		term_close "${f##*/} saved, ${P_NAME[$i]} is up to date" "$GR"
	else
		term_close "${f##*/} saved, but not applied" "$YE"
	fi
}

do_cf_edit() { # e on a project : edit a copy, check it, back up, replace
	local i=$GI f old tmp rc
	[[ -n $COMPOSE_CMD ]] || {
		toast "docker compose not found" "$RE"
		return
	}
	action_busy && return
	term_open "Edit — ${P_NAME[$i]}"
	if ! cf_pick "$i" "Edit"; then
		term_close "nothing changed"
		return
	fi
	f=$CFP
	if ! wf_get "$f" || [[ -z $WF_OLD ]] || ! wf_new < <(printf '%s' "$WF_OLD"); then
		term_close "${f##*/} could not be read" "$RE"
		return
	fi
	old=$WF_OLD tmp=$TMPF
	while :; do
		GATE_READ=1 edit_file "$tmp"
		rc=$?
		if ((rc == 2)) || [[ $(cat -- "$tmp" && printf x) == "${old}x" ]]; then
			rm -f -- "$tmp"
			term_close "nothing changed"
			return
		fi
		cf_diff <(printf '%s' "$old") "$tmp" "$f"
		cf_check "$i" "$tmp" "$f" && break
		printf '\n'
		if ! GATE_READ=1 confirm_yes "  Edit it again? (no = forget the change) [y/N] "; then
			rm -f -- "$tmp"
			term_close "nothing changed: compose did not accept it" "$YE"
			return
		fi
	done
	printf '\n'
	cf_put "$i" "$tmp" "$f" "$old"
	rm -f -- "$tmp"
}

do_cf_restore() { # U on a project : an older copy of one of its files
	local i=$GI f old b pick tmp
	[[ -n $COMPOSE_CMD ]] || {
		toast "docker compose not found" "$RE"
		return
	}
	action_busy && return
	term_open "Restore a file — ${P_NAME[$i]}"
	if ! cf_pick "$i" "Go on"; then
		term_close "nothing changed"
		return
	fi
	f=$CFP b=${CFP//\//%}
	WF_DIR="$CF_BACKUPS/${b//:/%}"
	wf_backups "${f##*/}.[0-9]*"
	if [[ -z $WF_LIST ]]; then
		term_close "no backup of ${f##*/} yet: the tool makes one before it writes" "$YE"
		return
	fi
	form_new
	form_add pick backup pick "" "the newest comes first; ←→ choose" "$WF_LIST"
	if ! form_run "Show the change" || ! wf_get "$f" || ! wf_open "$WF_DIR/$pick"; then
		term_close "nothing changed"
		return
	fi
	old=$WF_OLD tmp=$TMPF
	cf_diff <(printf '%s' "$old") "$tmp" "$f"
	cf_check "$i" "$tmp" "$f"
	printf '\n'
	cf_put "$i" "$tmp" "$f" "$old"
	rm -f -- "$tmp"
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
		if ((P_RUN[GI] > 0)); then do_logs; else compose_go "$GI" up; fi
		;;
	5) do_prune_row "$GI" ;;
	6)
		SI=$GI
		if ((GI < ${#SV_ID[@]})); then do_sw_tasks; else do_inspect; fi
		;;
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
	4) if ((P_RUN[GI] > 0)); then compose_go "$GI" stop; else compose_go "$GI" up; fi ;;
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
	if ! helper_ok; then
		term_close "the helper image is not here" "$RE"
		return
	fi
	printf '  %sMeasuring with a short-lived helper container that can only read them…%s\n\n' "$DI" "$R"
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

# Prune age filter: turned into one fixed moment at once, so the list and the
# prune mean the same (Docker's `until` takes a time stamp). An answer that is not understood cancels — a typo must never
# widen a deletion to "any age".
ask_age() { # -> PV_CUT ("" = any age), the moment an item must be older than; 1 when the answer is unusable
	local a n
	ask a "  Only items older than (e.g. 12h, 7d; empty = any age) "
	PV_CUT=""
	[[ -z $a ]] && return 0
	if [[ $a =~ ^([0-9]{1,5})([dhm])$ ]]; then
		n=$((10#${BASH_REMATCH[1]} * 60))
		case ${BASH_REMATCH[2]} in
		d) n=$((n * 1440)) ;;
		h) n=$((n * 60)) ;;
		esac
		PV_CUT=$((${EPOCHSECONDS:-$(date +%s)} - n))
		dt_to_iso $((PV_CUT / 86400))
		printf '  %smade before %s %02d:%02d UTC%s\n' "$DI" "$DT" $((PV_CUT % 86400 / 3600)) $((PV_CUT % 3600 / 60)) "$R"
		return 0
	fi
	printf '  %s"%s" is not an age like 12h or 7d — cancelled, nothing removed.%s\n' "$YE" "$a" "$R"
	return 1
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
	4) compose_go "$GI" restart ;;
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

SHELL_SH='if command -v bash >/dev/null 2>&1; then exec bash; else exec sh; fi'
do_shell() { # container index
	local i=$1
	[[ ${C_STATE[$i]} == running ]] || {
		toast "${C_NAME[$i]} is not running — press t to start it" "$YE"
		return
	}
	action_busy && return
	term_open "Shell — ${C_NAME[$i]}"
	printf '  %sbash when the image has it, else sh · exit to return%s\n\n' "$DI" "$R"
	run_tty dk_tty exec -it "${C_ID[$i]}" sh -c "$SHELL_SH"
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
	6)
		sw_sel L || return
		term_open "Logs — ${SV_NAME[$SI]}"
		PAGE_END=1
		page dk service logs --timestamps --tail 2000 "${SV_ID[$SI]}"
		PAGE_END=0
		term_close
		;;
	*) not_here L "logs work on containers, compose and swarm services" ;;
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
		page cf_config "$GI"
		;;
	6)
		if ((GI < ${#SV_ID[@]})); then
			term_open "Inspect — ${SV_NAME[$GI]}"
			page dk service inspect "${SV_ID[$GI]}"
		else
			term_open "Inspect — ${ND_HOST[GI - ${#SV_ID[@]}]}"
			page dk node inspect "${ND_ID[GI - ${#SV_ID[@]}]}"
		fi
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

# --- Port conflicts before `run` / `up` -----------------------------------------
# What a start wants to publish (PW_*) is compared with the ports of the other
# containers and, when the engine runs on this machine, with the listeners of
# lib/ports.sh. Nothing is refused: the findings are shown and the user decides.
PW_IP=() PW_LO=() PW_HI=() PW_PR=() PW_ANY=() # ANY: one free port of the range is enough
PH_IP=() PH_LO=() PH_HI=() PH_PR=() PH_BY=()  # ports that are taken, and by what
PC_HIT=()                                     # the conflicts, as text
PC_NOTE=""                                    # what could not be checked

port_range() { # "80" or "80-90" -> PR_LO PR_HI; 1 when it is neither
	[[ $1 =~ ^([0-9]{1,5})(-([0-9]{1,5}))?$ ]] || return 1
	PR_LO=$((10#${BASH_REMATCH[1]}))
	PR_HI=$((10#${BASH_REMATCH[3]:-${BASH_REMATCH[1]}}))
	((PR_LO > 0 && PR_HI >= PR_LO && PR_HI <= 65535))
}

port_want() { # host-ip host-ports container-ports proto : one published port to check
	local lo hi any=0
	[[ -n $2 && $2 != 0 ]] || return 0 # docker picks a free port itself
	if ! port_range "$2"; then
		PC_NOTE+="${PC_NOTE:+ · }port \"$2\" was not understood"
		return 0
	fi
	lo=$PR_LO hi=$PR_HI
	((hi > lo)) && port_range "$3" && ((PR_LO == PR_HI)) && any=1
	PW_IP+=("$1") PW_LO+=("$lo") PW_HI+=("$hi") PW_PR+=("${4:-tcp}") PW_ANY+=("$any")
}

port_spec() { # [ip:][host:]container[/proto], or target=…,published=… : what `-p` takes
	local s=$1 pr=tcp ip="" h="" c="" kv k IFS=,
	if [[ $s == *=* ]]; then
		for kv in $s; do
			k=${kv%%=*}
			kv=${kv#*=}
			case $k in target) c=$kv ;; published) h=$kv ;; protocol) pr=$kv ;; host_ip) ip=$kv ;; esac
		done
	else
		[[ $s == */* ]] && pr=${s##*/} && s=${s%/*}
		c=${s##*:}
		if [[ $s == *:* ]]; then
			s=${s%:*}
			h=${s##*:}
			[[ $s == *:* ]] && ip=${s%:*}
		fi
	fi
	ip=${ip#[}
	port_want "${ip%]}" "$h" "$c" "$pr"
}

port_overlap() { # ip ip : can both not be bound at once? "" = every address, IPv4 and IPv6
	local a=$1 b=$2 t
	[[ $a == "*" ]] && a=""
	[[ $b == "*" ]] && b=""
	a=${a#::ffff:}
	b=${b#::ffff:}
	[[ -z $a || -z $b || $a == "$b" ]] && return 0
	# "::" usually takes IPv4 as well. 0.0.0.0 never takes an IPv6 address.
	[[ $a == :: || $b == :: ]] && return 0
	[[ $b == 0.0.0.0 ]] && t=$a && a=$b && b=$t
	[[ $a == 0.0.0.0 && $b != *:* ]]
}

ports_held() { # [own compose project] : fill PH_* ; what cannot be read goes to PC_NOTE
	local out name proj list item t pr ip p line f pid nc i n lo hi
	PH_IP=() PH_LO=() PH_HI=() PH_PR=() PH_BY=()
	local -a own=()
	if out=$(ut_tmo 30 dk ps --no-trunc --format '{{.Names}}|{{.Label "com.docker.compose.project"}}|{{.Ports}}' 2>/dev/null); then
		while IFS='|' read -r name proj list; do
			list=${list%$'\r'}
			while [[ -n $list ]]; do
				item=${list%%, *}
				if [[ $item == "$list" ]]; then list=""; else list=${list#*, }; fi
				[[ $item == *"->"* ]] || continue
				pr=${item##*/}
				t=${item%%->*}
				p=${t##*:}
				ip=${t%:*}
				ip=${ip#[}
				port_range "$p" || continue
				if [[ -n ${1:-} && $proj == "$1" ]]; then
					own+=("$pr $PR_LO $PR_HI") # the same project: `up` keeps or replaces it
					continue
				fi
				PH_IP+=("${ip%]}") PH_LO+=("$PR_LO") PH_HI+=("$PR_HI") PH_PR+=("$pr")
				PH_BY+=("container $name")
			done
		done <<<"$out"
	else
		PC_NOTE+="${PC_NOTE:+ · }the other containers could not be read"
	fi
	# The listeners of this machine say nothing about an engine elsewhere.
	if ! engine_local; then
		PC_NOTE+="${PC_NOTE:+ · }the engine is reached over the network: only its containers were checked"
		return 0
	fi
	pt_detect
	if ! out=$(pt_collect) || [[ $out != *"L|"* ]]; then
		PC_NOTE+="${PC_NOTE:+ · }the listeners of this machine could not be read"
		return 0
	fi
	[[ $PT_BK == lsof && ${EUID:-0} != 0 ]] &&
		PC_NOTE+="${PC_NOTE:+ · }only listeners of your own programs are visible without root"
	nc=${#PH_IP[@]}
	while IFS='|' read -r line pr _ ip p pid name _; do
		[[ $line == L && $p =~ ^[0-9]{1,5}$ ]] || continue
		# Docker's own proxy for a port that a container holds is no second holder.
		n=0
		for ((i = 0; i < nc; i++)); do
			[[ ${PH_PR[i]} == "$pr" ]] && ((p >= PH_LO[i] && p <= PH_HI[i])) && n=1 && break
		done
		for f in ${own[@]+"${own[@]}"}; do
			read -r t lo hi <<<"$f"
			[[ $t == "$pr" ]] && ((p >= lo && p <= hi)) && n=1
		done
		((n)) && continue
		PH_IP+=("$ip") PH_LO+=("$p") PH_HI+=("$p") PH_PR+=("$pr")
		PH_BY+=("${name:-another program}${pid:+ (pid $pid)}")
	done <<<"$out"
	return 0
}

engine_local() { # 0 when the engine's ports are this machine's ports
	local h=$CTX
	[[ $h == default ]] && h=${DOCKER_HOST:-unix://}
	[[ $h == *://* ]] ||
		h=$(ut_tmo 20 dk context inspect --format '{{.Endpoints.docker.Host}}' "$h" 2>/dev/null)
	case $h in unix://* | npipe://*) return 0 ;; esac
	return 1
}

ports_compare() { # PW_* against PH_* -> PC_HIT
	local i j p last who free text
	PC_HIT=()
	for ((i = 0; i < ${#PW_LO[@]}; i++)); do
		free=0 text=""
		for ((p = PW_LO[i]; p <= PW_HI[i]; p++)); do
			who="" last=$p
			for ((j = 0; j < ${#PH_LO[@]}; j++)); do
				[[ ${PH_PR[j]} == "${PW_PR[i]}" ]] || continue
				((p >= PH_LO[j] && p <= PH_HI[j])) || continue
				port_overlap "${PW_IP[i]}" "${PH_IP[j]}" || continue
				who="${PH_BY[j]} on ${PH_IP[j]:-every address}"
				break
			done
			if [[ -z $who ]]; then
				free=$((free + 1))
				((PW_ANY[i])) && break
			else
				text+="$p/${PW_PR[i]} is held by $who$US"
			fi
		done
		((PW_ANY[i] && free)) && continue
		while [[ -n $text ]]; do
			PC_HIT+=("${text%%"$US"*}")
			text=${text#*"$US"}
		done
	done
	# The same port twice in one start fails as well.
	for ((i = 0; i < ${#PW_LO[@]}; i++)); do
		for ((j = i + 1; j < ${#PW_LO[@]}; j++)); do
			((PW_ANY[i] || PW_ANY[j])) && continue
			[[ ${PW_PR[i]} == "${PW_PR[j]}" ]] || continue
			((PW_LO[i] <= PW_HI[j] && PW_LO[j] <= PW_HI[i])) || continue
			port_overlap "${PW_IP[i]}" "${PW_IP[j]}" &&
				PC_HIT+=("${PW_LO[j]}/${PW_PR[j]} is asked for twice by this start")
		done
	done
	return 0
}

ports_ask() { # show PC_HIT and PC_NOTE; 0 = go on
	local h
	ctl_clean h "$PC_NOTE"
	[[ -n $h ]] && printf '  %sports: %s%s\n\n' "$DI" "$h" "$R"
	((${#PC_HIT[@]})) || return 0
	printf '  %sPorts that are already taken:%s\n' "$YE" "$R"
	for h in "${PC_HIT[@]}"; do
		ctl_clean h "$h"
		printf '    %s\n' "$h"
	done | act_list
	printf '\n  The engine will most likely refuse to start it.\n\n'
	confirm_yes "  Start it anyway? [y/N] "
}

run_ports() { # docker-run-args... : 1 when a port is taken and the user gives up
	local a
	PW_IP=() PW_LO=() PW_HI=() PW_PR=() PW_ANY=() PC_NOTE=""
	while (($#)); do
		a=$1
		shift
		while [[ $a == -[dit]?* ]]; do a=-${a:2}; done # -dp 80:80
		case $a in
		-p | --publish) port_spec "${1:-}" ;;
		--publish=*) port_spec "${a#*=}" ;;
		-p?*)
			a=${a#-p}
			port_spec "${a#=}"
			;;
		-e | -v | -l | --name | --env | --label | --volume | --mount) ;; # their value is no port option
		--network=host | --net=host)
			PC_NOTE="host network: the image's own ports are not known before it runs"
			;;
		--network | --net)
			[[ ${1:-} == host ]] && PC_NOTE="host network: the image's own ports are not known before it runs"
			;;
		*) continue ;;
		esac
		case $a in -p | --publish | -e | -v | -l | --name | --env | --label | --volume | --mount | --network | --net)
			(($#)) && shift ;;
		esac
	done
	((${#PW_LO[@]})) || [[ -n $PC_NOTE ]] || return 0
	if ((${#PW_LO[@]})); then
		act_status "checking the ports…"
		ports_held
		ports_compare
	else
		PC_HIT=()
	fi
	printf '\n'
	ports_ask
}

# `docker compose config` prints the resolved project in one fixed shape, so a
# few lines of state are enough: services → a service → ports → its entries.
compose_ports() { # stdin: compose config -> PW_*
	local line t n top="" si=-1 ci=-1 pin=-1 k v ip="" h="" c="" pr=tcp have=0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		t=${line#"${line%%[! ]*}"}
		[[ -n $t && $t != \#* ]] || continue
		n=$((${#line} - ${#t}))
		if ((pin >= 0)) && { ((n < pin)) || { ((n == pin)) && [[ $t != "-"* ]]; }; }; then
			((have)) && port_want "$ip" "$h" "$c" "$pr"
			pin=-1 have=0
		fi
		if ((n == 0)); then
			top=$t si=-1 ci=-1
			continue
		fi
		[[ $top == services: ]] || continue
		if ((pin < 0)); then
			((si < 0)) && si=$n
			if ((n == si)); then
				ci=-1
			else
				((ci < 0)) && ci=$n
				((n == ci)) && [[ $t == ports: ]] && pin=$n
			fi
			continue
		fi
		if [[ $t == "- "* ]]; then
			((have)) && port_want "$ip" "$h" "$c" "$pr"
			ip="" h="" c="" pr=tcp have=0
			t=${t#- }
			t=${t#"${t%%[! ]*}"}
		fi
		if [[ $t == [a-z_]*": "* ]]; then
			k=${t%%:*}
			v=${t#*: }
			v=${v#[\"\']}
			v=${v%[\"\']}
			have=1
			case $k in target) c=$v ;; published) h=$v ;; protocol) pr=$v ;; host_ip) ip=$v ;; esac
		else # the short form of docker-compose v1
			t=${t#[\"\']}
			port_spec "${t%[\"\']}"
		fi
	done
	((have)) && port_want "$ip" "$h" "$c" "$pr"
	return 0
}

# --- Containers: another name, an image of it, a shell as somebody -----------------
name_ok() { [[ $1 =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]+$ ]]; } # what the engine takes for containers, volumes and networks

do_rename() { # n : a container's name, or one more name for an image
	need_engine || return
	sel_gi || return
	case $SHEET in
	0) ;;
	1)
		do_tag
		return
		;;
	*)
		not_here n "renames a container, gives an image another name"
		return
		;;
	esac
	action_busy && return
	local id=${C_ID[$GI]} old=${C_NAME[$GI]} new i
	term_open "Rename — $old"
	[[ -n ${C_PROJ[$GI]} ]] && printf '  %sIt belongs to the compose project %s: the next up may make a new one under the old name.%s\n\n' "$YE" "${C_PROJ[$GI]}" "$R"
	ask new "  new name " "$old"
	if [[ $new == "$old" ]]; then
		term_close "nothing changed"
		return
	elif ! name_ok "$new"; then
		term_close "a name has letters, digits, _ . - and starts with a letter or digit" "$RE"
		return
	fi
	for ((i = 0; i < ${#C_NAME[@]}; i++)); do
		[[ ${C_NAME[$i]} == "$new" ]] || continue
		term_close "$new is taken" "$RE"
		return
	done
	printf '\n  Other containers that reach it by its name have to be told.\n\n'
	if ! confirm_yes "  Rename $old to $new? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	printf '\n'
	if run_shown dk rename "$id" "$new"; then term_close "$old is $new now" "$GR"; else term_close "rename failed" "$RE"; fi
}

ref_ok() { # image name : plausible, and never an option
	[[ $1 =~ ^[a-zA-Z0-9][a-zA-Z0-9._:/-]*$ && $1 != *[/:] && ${#1} -le 255 ]]
}

ref_split() { # image name -> RF_REG (registry) RF_REPO RF_TAG
	local r=$1 a=${1%%/*}
	RF_REG=docker.io RF_TAG=latest
	if [[ $r == */* && ($a == *.* || $a == *:* || $a == localhost) ]]; then
		RF_REG=$a
		r=${r#*/}
	fi
	[[ ${r##*/} == *:* ]] && RF_TAG=${r##*:} && r=${r%:*}
	RF_REPO=$r
}

ref_owner() { # image name -> RO, the id of the image that has that name now ("" = none)
	local i n=$1
	RO=""
	[[ ${n##*/} == *:* ]] || n+=":latest"
	for ((i = 0; i < ${#I_ID[@]}; i++)); do
		[[ "${I_REPO[$i]}:${I_TAG[$i]}" == "$n" ]] && RO=${I_ID[$i]}
	done
	return 0
}

ref_ask() { # var prompt : a new image name; says when it moves ; 1 = no usable answer
	local _r
	ask _r "$2"
	[[ -n $_r ]] || return 1
	if ! ref_ok "$_r"; then
		printf '  %sThat is no image name like user/app:1.2 or registry.example.com/app:1.2%s\n' "$RE" "$R"
		return 1
	fi
	ref_owner "$_r"
	[[ -n $RO ]] && printf '\n  %s%s is the name of the image %s now: it moves to the new one.%s\n' "$YE" "$_r" "$RO" "$R"
	printf -v "$1" '%s' "$_r"
}

do_commit() { # C : an image from a container as it is now
	need_engine || return
	((SHEET == 0)) || {
		not_here C "makes an image from a container"
		return
	}
	sel_gi || return
	action_busy && return
	local id=${C_ID[$GI]} nm=${C_NAME[$GI]} ref
	term_open "Image from $nm"
	printf '  Takes the files of the container as they are now, with its settings.\n'
	printf '  %sNot in it: what is in volumes and mounted folders.%s\n' "$DI" "$R"
	printf '  %sIn it, for everybody who gets the image: its environment and its files, secrets too.%s\n\n' "$YE" "$R"
	if ! ref_ask ref "  name of the new image (name:tag, empty cancels) "; then
		term_close "no image made"
		return
	fi
	printf '\n'
	[[ ${C_STATE[$GI]} == running ]] && printf '  The container is paused while it is read.\n'
	if ! confirm_yes "  Make the image $ref from $nm? [y/N] "; then
		term_close "no image made"
		return
	fi
	printf '\n'
	if run_shown dk commit "$id" "$ref"; then term_close "image $ref made" "$GR"; else term_close "commit failed" "$RE"; fi
}

who_check() { # form check of do_shell_as
	if [[ -n $user && ! $user =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*(:[A-Za-z0-9_][A-Za-z0-9_.-]*)?$ ]]; then
		form_bad user "a name or number, with :group when you want one"
	elif [[ -n $dir && ($dir != /* || $dir == *[[:cntrl:]]*) ]]; then
		form_bad dir "an absolute path in the container"
	else
		return 0
	fi
	return 1
}

do_shell_as() { # w : a shell as a chosen user, in a chosen folder
	need_engine || return
	((SHEET == 0)) || {
		not_here w "opens a shell in a container as a user you name"
		return
	}
	sel_gi || return
	local i=$GI user="" dir=""
	local -a o=()
	[[ ${C_STATE[$i]} == running ]] || {
		toast "${C_NAME[$i]} is not running — press t to start it" "$YE"
		return
	}
	action_busy && return
	term_open "Shell as — ${C_NAME[$i]}"
	form_new
	form_add user user text "${X_USER[$i]:-}" "name or number, also user:group; empty = the image's own"
	form_add dir folder text "${X_WDIR[$i]:-}" "where it starts; empty = the image's own"
	if ! form_run "Open the shell" who_check; then
		term_close "no shell opened"
		return
	fi
	[[ -n $user ]] && o+=(-u "$user")
	[[ -n $dir ]] && o+=(-w "$dir")
	run_tty dk_tty exec -it ${o[@]+"${o[@]}"} "${C_ID[$i]}" sh -c "$SHELL_SH"
	TERM_NOWAIT=1
	term_close "left ${C_NAME[$i]}"
}

# --- Images: another name, push, save, load, scan ------------------------------------
do_tag() { # n on images
	local id=${I_ID[$GI]} ref
	action_busy && return
	item_key 1 "$GI"
	term_open "Another name — $IK"
	printf '  The image gets one more name; the old one stays until you remove it (d).\n'
	printf '  %sTo push it, the name starts with the registry: registry.example.com/team/app:1.2%s\n\n' "$DI" "$R"
	if ! ref_ask ref "  new name (empty cancels) "; then
		term_close "nothing changed"
		return
	fi
	printf '\n'
	if ! confirm_yes "  Name it $ref? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	printf '\n'
	if run_shown dk tag "$id" "$ref"; then term_close "named $ref" "$GR"; else term_close "the name was not taken" "$RE"; fi
}

do_push() { # P on images
	need_engine || return
	((SHEET == 1)) || {
		not_here P "pushes an image to its registry"
		return
	}
	sel_gi || return
	action_busy && return
	local ref="${I_REPO[$GI]}:${I_TAG[$GI]}" i kind="no login is saved for it here (system sheet: Registry logins)"
	if [[ $ref == *"<none>"* ]]; then
		toast "it has no name yet — n gives it one" "$YE"
		return
	fi
	ref_split "$ref"
	term_open "Push — $ref"
	for ((i = 0; i < ${#REG_NAME[@]}; i++)); do [[ ${REG_NAME[$i]} == "$RF_REG" ]] && kind="saved, ${REG_KIND[$i]}"; done
	ctl_clean kind "$kind"
	printf '  registry   : %s%s%s\n  repository : %s\n  tag        : %s\n  image      : %s (%s)\n  login      : %s\n\n' \
		"$B" "$RF_REG" "$R" "$RF_REPO" "$RF_TAG" "${I_ID[$GI]}" "${I_SIZE[$GI]}" "$kind"
	if [[ $RF_REG == docker.io && $RF_REPO != */* ]]; then
		printf '  %sThe names without a user belong to Docker. Name it you/%s first (n).%s\n' "$RE" "$RF_REPO" "$R"
		term_close "not pushed: the name has no user or registry" "$YE"
		return
	fi
	printf '  Everybody who may read that repository gets the image. What the tag holds\n  there now is replaced.\n\n'
	if ! confirm_yes "  Push to $RF_REG/$RF_REPO:$RF_TAG? [y/N] "; then
		term_close "not pushed"
		return
	fi
	printf '\n'
	if run_shown dk push "$ref"; then term_close "pushed $ref" "$GR"; else term_close "push failed" "$RE"; fi
}

dest_check() { # form check: dest -> real, a folder here that can be written
	local p
	pf_typed p "$dest" "$PWD"
	if ! pf_real real "$p"; then
		form_bad dest "no such folder on this machine"
	elif [[ ! -w $real ]]; then
		form_bad dest "this folder is not writable"
	else
		return 0
	fi
	return 1
}

dest_ask() { # button -> dest, real (the caller's) ; 1 = cancelled
	form_new
	form_add dest "folder here" text "$PWD" "the file goes into this folder; nothing there is replaced"
	form_run "$1" dest_check
}

dest_free() { # needed-kb : says what is free in $real ; 1 when it is not enough
	local need
	ut_free "$real"
	[[ -n $BFREE ]] || {
		printf '  free   : not known\n\n'
		return 0
	}
	kb_human "$1"
	need=$KBH
	kb_human "$BFREE"
	printf '  free   : %s\n\n' "$KBH"
	((BFREE > $1)) && return 0
	printf '  %sIt needs up to %s: that does not fit there.%s\n' "$RE" "$need" "$R"
	return 1
}

do_save() { # B on images : the selected or the marked ones, in one file
	local dest real="" i out kb=0 n name stage host
	local -a refs=()
	if marked_list; then :; else
		sel_gi || return
		MG=("$GI")
	fi
	action_busy && return
	for i in "${MG[@]}"; do
		item_key 1 "$i"
		refs+=("$IK")
	done
	n=${#refs[@]}
	term_open "Save to a file — $([[ $n == 1 ]] && printf '%s' "${refs[0]}" || printf '%s images' "$n")"
	if ! dest_ask "Go on"; then
		term_close "nothing saved"
		return
	fi
	act_status "measuring…"
	if ! out=$(ut_tmo 60 dk image inspect --format '{{.Size}}' "${refs[@]}" 2>&1); then
		ctl_clean out "${out%%$'\n'*}"
		printf '  %s\n' "$out"
		term_close "the image could not be read" "$RE"
		return
	fi
	for i in $out; do
		i=${i%$'\r'}
		[[ $i =~ ^[0-9]{1,15}$ ]] && kb=$((kb + i / 1024 + 1))
	done
	now_text out
	out=${out//[-:]/}
	name="images-$n-${out/ /-}.tar"
	if ((n == 1)); then
		name=${refs[0]##*/}
		name="${name//[!a-zA-Z0-9._-]/-}-${out/ /-}.tar"
	fi
	kb_human "$kb"
	ctl_clean out "$real/$name"
	printf '  image  : %s\n' "${refs[@]}" | act_list
	printf '  file   : %s\n  size   : up to %s\n' "$out" "$KBH"
	if ! dest_free "$kb"; then
		term_close "not enough room there" "$RE"
		return
	elif ! confirm_yes "  Save it? [y/N] "; then
		term_close "nothing saved"
		return
	fi
	printf '\n'
	if ! gate "docker save -o $real/$name ${refs[*]}"; then
		term_close
		return
	fi
	stage=$(mktemp -d "$real/.toolbox-save.XXXXXX") || {
		term_close "no folder can be made in $real" "$RE"
		return
	}
	cp_host host "$stage"
	if ! run_shown dk save -o "$host/$name" "${refs[@]}"; then
		rm -rf -- "$stage"
		term_close "save failed — nothing was kept" "$RE"
		return
	fi
	chmod 600 "$stage/$name" 2>/dev/null # an image may hold secrets
	act_status "reading it back…"
	if ! img_names "$stage/$name"; then
		rm -rf -- "$stage"
		term_close "the file could not be read back — nothing was kept" "$RE"
	elif [[ -e $real/$name || -L $real/$name ]] || ! mv -- "$stage/$name" "$real/$name"; then
		term_close "$name is there already; the new file is in $stage" "$YE"
	else
		rm -rf -- "$stage"
		clear_marks
		printf '  %s✔ read back: %s%s\n' "$GR" "$out" "$R"
		term_close "saved to $out" "$GR"
	fi
}

img_names() { # archive -> IMN, the image names in it ; 1 = it is no whole image archive
	local out l
	IMN=()
	out=$(
		set -o pipefail
		tar -tf "$1" 2>/dev/null | LC_ALL=C grep -x 'manifest.json'
	) || return 1
	out=$(tar -xOf "$1" manifest.json 2>/dev/null) || return 1
	while IFS= read -r l; do
		ref_ok "$l" && IMN+=("$l")
	done < <(printf '%s\n' "$out" | tr '\n' ' ' | LC_ALL=C awk '{
		while (match($0, /"RepoTags"[ ]*:[ ]*\[[^]]*\]/)) {
			t = substr($0, RSTART, RLENGTH); $0 = substr($0, RSTART + RLENGTH)
			sub(/^[^[]*\[/, "", t)
			while (match(t, /"[^"]*"/)) { print substr(t, RSTART + 1, RLENGTH - 2); t = substr(t, RSTART + RLENGTH) }
		}
	}')
	return 0
}

do_load() { # U on images
	local f t l kb
	action_busy && return
	term_open "Load images from a file"
	if ! pick_file f "$PWD" '*.tar*'; then
		term_close "nothing loaded"
		return
	fi
	act_status "looking into the file…"
	if ! img_names "$f"; then
		printf '  %sIt is no image archive, or it is damaged (docker save makes them).%s\n' "$RE" "$R"
		term_close "nothing loaded" "$RE"
		return
	fi
	kb=$(wc -c <"$f")
	kb=$((${kb//[!0-9]/} / 1024))
	kb_human "$kb"
	printf '  size   : %s\n  holds  :\n' "$KBH"
	((${#IMN[@]})) || printf '    images without a name\n'
	for l in ${IMN[@]+"${IMN[@]}"}; do
		ref_owner "$l"
		printf '    %s%s\n' "$l" "${RO:+   now the name of $RO, and then of this image}"
	done | act_list
	t="not known from here"
	if engine_local && [[ $OS_NAME == Linux ]]; then
		log_root
		ut_free "$LOG_ROOT"
		[[ -n $BFREE ]] && kb_human "$BFREE" && t="$KBH in $LOG_ROOT"
		if [[ -n $BFREE ]] && ((BFREE <= kb)); then
			printf '  %sOnly %s is free for the engine: it does not fit.%s\n' "$RE" "$KBH" "$R"
			term_close "not enough room for the engine" "$RE"
			return
		fi
	fi
	printf '  free   : %s\n\n  Only load files from a source you trust: what you start from them runs here.\n\n' "$t"
	if ! confirm_yes "  Load it? [y/N] "; then
		term_close "nothing loaded"
		return
	fi
	cp_host f "$f"
	printf '\n'
	if run_shown dk load -i "$f"; then term_close "images loaded" "$GR"; else term_close "load failed" "$RE"; fi
}

VS_ID=() VS_CNT=() VS_TXT=() # scanned images of this session: id, "critical/high", one line for the pane
VS_TPL_T='{{ range . }}{{ range .Vulnerabilities }}{{ .Vulnerability.Severity }}|{{ .VulnerabilityID }}|{{ .PkgName }}|{{ .InstalledVersion }}|{{ .FixedVersion }}{{ println }}{{ end }}{{ end }}'
VS_TPL_G='{{ range .Matches }}{{ .Vulnerability.Severity }}|{{ .Vulnerability.ID }}|{{ .Artifact.Name }}|{{ .Artifact.Version }}|{{ range .Vulnerability.Fix.Versions }}{{ . }} {{ end }}{{ println }}{{ end }}'

vs_of() { # image id -> VS, its index in VS_* ; 1 = not scanned
	for ((VS = 0; VS < ${#VS_ID[@]}; VS++)); do [[ ${VS_ID[$VS]} == "$1" ]] && return 0; done
	return 1
}

vs_run() { # trivy|grype image : its findings to BG_DIR/vs, what it says to the screen
	local h=${DOCKER_HOST:-}
	# The scanners know DOCKER_HOST, not docker's contexts.
	[[ -n $h || $CTX == default ]] || h=$(dk context inspect --format '{{.Endpoints.docker.Host}}' "$CTX" 2>/dev/null)
	h=${h%$'\r'}
	[[ -n $h ]] && local -x DOCKER_HOST=$h
	if [[ $1 == trivy ]]; then
		trivy image --image-src docker --scanners vuln --format template --template "$VS_TPL_T" "$2" >"$BG_DIR/vs"
	else
		printf '%s' "$VS_TPL_G" >"$BG_DIR/vs.tpl"
		grype "docker:$2" -o template -t "$BG_DIR/vs.tpl" >"$BG_DIR/vs"
	fi
}

vs_read() { # findings on stdin -> "critical high medium other", then the sorted table
	LC_ALL=C awk -F'|' '
		NF >= 4 {
			s = tolower($1)
			r = s == "critical" ? 1 : s == "high" ? 2 : s == "medium" ? 3 : 4
			if (seen[$0]++) next
			c[r]++
			l[r, c[r]] = sprintf("%-9s %-20s %-28s %-20s %s", s, $2, $3, $4, $5 == "" || $5 == " " ? "no fix yet" : "fixed in " $5)
		}
		END {
			print c[1] + 0, c[2] + 0, c[3] + 0, c[4] + 0
			for (r = 1; r <= 4; r++) for (i = 1; i <= c[r]; i++) print l[r, i]
		}'
}

do_scan() { # T on images : known weak spots, with the scanner that is installed
	need_engine || return
	((SHEET == 1)) || {
		not_here T "looks for known weak spots in an image"
		return
	}
	sel_gi || return
	action_busy && return
	local id=${I_ID[$GI]} p="" c h m o t
	command -v grype >/dev/null 2>&1 && p=grype
	command -v trivy >/dev/null 2>&1 && p=trivy
	item_key 1 "$GI"
	term_open "Scan — $IK"
	if [[ -z $p ]]; then
		printf '  Neither trivy nor grype is installed. One of them is enough:\n'
		printf '    https://trivy.dev     https://github.com/anchore/grype\n'
		term_close "no scanner installed" "$YE"
		return
	fi
	printf '  %s reads the image through docker and compares it with its database of known\n  weak spots. It downloads that database first when it is missing or old: some\n  hundred MB, kept in its own cache. A large image takes minutes.\n\n' "$p"
	if ! confirm_yes "  Scan $IK with $p? [y/N] "; then
		term_close "not scanned"
		return
	fi
	printf '\n'
	if ! run_shown vs_run "$p" "$IK"; then
		term_close "$p could not scan it" "$RE"
		return
	elif [[ -n $GATE ]]; then
		term_close
		return
	fi
	vs_read <"$BG_DIR/vs" >"$BG_DIR/vs.list"
	read -r c h m o <"$BG_DIR/vs.list"
	now_text t
	vs_of "$id"
	VS_ID[VS]=$id VS_CNT[VS]="$c/$h"
	VS_TXT[VS]="$c critical · $h high · $m medium · $o other ($p, ${t:11:5})"
	printf '  %s\n\n' "${VS_TXT[$VS]}"
	((c + h + m + o)) && page sed 1d "$BG_DIR/vs.list"
	if ((c)); then term_close "$c critical, $h high" "$RE"; elif ((h)); then term_close "$h high" "$YE"; else term_close "nothing critical or high" "$GR"; fi
}

# --- Volumes: browse, back up, restore ---------------------------------------------
# Everything goes through a container of the pinned helper image that sees this one
# volume, no network and nothing else, so it works wherever the engine keeps it.
vol_run() { # ro|rw volume script args…
	local o=",readonly" s=$3
	local -a c=(--cap-add DAC_READ_SEARCH)
	if [[ $1 == rw ]]; then
		o=""
		c=(--cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER --cap-add FSETID --cap-add MKNOD)
	fi
	set -- "$2" "${@:4}"
	dk run -i --rm --name "toolbox-helper-$$-$RANDOM" --network none --log-driver none --read-only --cap-drop ALL "${c[@]}" \
		--security-opt no-new-privileges --user 0 --entrypoint sh \
		--mount "type=volume,src=$1,dst=/v$o" "$LOG_IMAGE" -c "$s" sh "${@:2}"
}

# shellcheck disable=SC2016
VOL_LS='p=/v$1
r=$(readlink -f "$p")
case $r in /v | /v/*) ;; *) echo N; echo "$1 is a link out of the volume, to $(readlink "$p")"; exit ;; esac
if [ -d "$r" ]; then
	echo D; echo "folder $1"; echo; ls -lAh "$r/"
elif [ -f "$r" ]; then
	echo F; echo "file $1 ($(wc -c <"$r") bytes)"; echo
	if [ "$(head -c 4096 "$r" | wc -c)" != "$(head -c 4096 "$r" | tr -d "\000" | wc -c)" ]; then
		echo "not a text; the first 4 KB:"; hexdump -C -n 4096 "$r"
	else
		head -c 1048576 "$r"
		[ "$(wc -c <"$r")" -le 1048576 ] || { echo; echo "… only the first MB is shown"; }
	fi
elif [ -e "$r" ]; then echo N; echo "$1 is neither a file nor a folder"
else echo N; echo "$1 is not there"; fi'
# shellcheck disable=SC2016
VOL_SIZE='echo "$(du -sk /v | cut -f1) $(find /v -mindepth 1 ! -type s -print0 | tr -dc "\000" | wc -c)"'
# The old content goes only after the whole archive is unpacked beside it.
# shellcheck disable=SC2016
VOL_IN='set -e
t=$(mktemp -d /v/.toolbox-restore.XXXXXX)
trap "rm -rf \"$t\"" EXIT
tar -xzf - -C "$t"
find /v -mindepth 1 -maxdepth 1 ! -path "$t" -exec rm -rf {} +
chown "$(stat -c %u:%g "$t")" /v
chmod "$(stat -c %a "$t")" /v
find "$t" -mindepth 1 -maxdepth 1 -exec mv {} /v/ \;'

helper_ok() { # the helper image is here, or is fetched once ; 1 = no (said)
	dk image inspect "$LOG_IMAGE" >/dev/null 2>&1 && return 0
	printf '  %sThis uses a small helper image, fetched once (4 MB).%s\n' "$DI" "$R"
	run_shown dk pull "$LOG_IMAGE" || return 1
	[[ -z $GATE ]] || return 1 # a dry run did not fetch it, so nothing can be read
	printf '\n'
}

vol_users() { # volume -> VU_RUN VU_OFF, its containers that run / do not ; 1 = the engine did not say
	local out n s
	VU_RUN="" VU_OFF=""
	out=$(ut_tmo 30 dk ps -a --filter "volume=$1" --format '{{.Names}}|{{.State}}' 2>/dev/null) || return 1
	while IFS='|' read -r n s; do
		[[ -n $n && $n != toolbox-helper-* ]] || continue # ours may still be on its way out
		case ${s%$'\r'} in
		exited | created | dead) VU_OFF+="${VU_OFF:+, }$n" ;;
		*) VU_RUN+="${VU_RUN:+, }$n" ;;
		esac
	done <<<"$out"
	return 0
}

vol_there() { # volume -> VT = yes | no | unknown
	local out
	VT=yes
	out=$(ut_tmo 30 dk volume inspect --format '{{.Name}}' "$1" 2>&1) && return 0
	case $out in *"o such volume"* | *"not found"*) VT=no ;; *) VT=unknown ;; esac
}

do_vol_browse() { # f on volumes : read only
	local v=${V_NAME[$GI]} p=/ a k
	action_busy && return
	term_open "Browse — $v"
	if ! helper_ok; then
		term_close "the helper image is not here" "$RE"
		return
	fi
	while :; do
		act_status "reading…"
		if ! vol_run ro "$v" "$VOL_LS" "$p" </dev/null >"$BG_DIR/vb" 2>"$BG_DIR/vb.err"; then
			IFS= read -r a <"$BG_DIR/vb.err"
			ctl_clean a "$a"
			printf '  %s\n' "$a"
			term_close "the volume could not be read" "$RE"
			return
		fi
		IFS= read -r k <"$BG_DIR/vb"
		page sed 1d "$BG_DIR/vb"
		[[ $k == D ]] || p=${p%/*}
		[[ -n $p ]] || p=/
		printf '\n'
		ctl_clean a "$p"
		ask a "  open what in $a (a name, a path, .. = up; empty = done) "
		[[ -n $a ]] || break
		[[ $a == /* ]] || a="$p/$a"
		cp_norm p "$a"
		printf '\n'
	done
	TERM_NOWAIT=1
	term_close
}

vol_tar() { # volume file : the volume as a .tar.gz
	vol_run ro "$1" 'tar -C /v -czf - .' </dev/null >"$2"
}

vol_untar() { # volume file
	vol_run rw "$1" "$VOL_IN" <"$2"
}

tgz_read() { # file -> TGN entries below the top, their names in BG_DIR/tgz ; 1 = damaged or no .tar.gz
	gzip -t <"$1" 2>/dev/null || return 1
	(
		set -o pipefail
		gzip -dc <"$1" | tar -tf - 2>/dev/null >"$BG_DIR/tgz"
	) || return 1
	TGN=$(LC_ALL=C grep -vcx '\./*' "$BG_DIR/tgz")
	return 0
}

do_vol_backup() { # B on volumes
	local v=${V_NAME[$GI]} dest real="" kb="" n="" name ts shown f
	action_busy && return
	term_open "Back up a volume — $v"
	if ! helper_ok; then
		term_close "the helper image is not here" "$RE"
		return
	elif ! dest_ask "Go on"; then
		term_close "nothing backed up"
		return
	fi
	act_status "measuring the volume…"
	read -r kb n < <(vol_run ro "$v" "$VOL_SIZE" </dev/null 2>"$BG_DIR/vb.err")
	if [[ ! $kb =~ ^[0-9]{1,15}$ || ! $n =~ ^[0-9]{1,12}$ ]]; then
		IFS= read -r f <"$BG_DIR/vb.err"
		ctl_clean f "$f"
		printf '  %s\n' "$f"
		term_close "the volume could not be read" "$RE"
		return
	fi
	now_text ts
	ts=${ts//[-:]/}
	name="$v-${ts/ /-}.tar.gz"
	ctl_clean shown "$real/$name"
	kb_human "$kb"
	printf '  volume : %s (%s, %s files and folders)\n  file   : %s\n' "$v" "$KBH" "$n" "$shown"
	if ! dest_free "$kb"; then
		term_close "not enough room there" "$RE"
		return
	fi
	if ! vol_users "$v"; then
		printf '  %sWhich containers use it could not be read.%s\n\n' "$YE" "$R"
		VU_RUN="?"
	elif [[ -n $VU_RUN ]]; then
		printf '  %sIn use by %s: a file that changes while it is read can be broken in\n  the backup. Stop it first, and dump a database with the db or backup tool.%s\n\n' "$YE" "$VU_RUN" "$R"
	fi
	if ! confirm_yes "  Back it up? [y/N] "; then
		term_close "nothing backed up"
		return
	fi
	printf '\n'
	gate "back up the volume $v to $real/$name" || {
		term_close
		return
	}
	f=$(umask 077 && mktemp "$real/.toolbox-backup.XXXXXX") || {
		term_close "no file can be made in $real" "$RE"
		return
	}
	if ! run_shown vol_tar "$v" "$f"; then
		rm -f -- "$f"
		term_close "the backup failed — nothing was kept" "$RE"
		return
	fi
	act_status "reading it back…"
	if ! tgz_read "$f" || ((TGN < n && ${#VU_RUN} == 0)); then
		rm -f -- "$f"
		printf '  %sRead back, it is not complete (%s of %s entries): nothing was kept.%s\n' "$RE" "${TGN:-0}" "$n" "$R"
		term_close "the backup was not complete — nothing was kept" "$RE"
		return
	fi
	if [[ -e $real/$name || -L $real/$name ]] || ! mv -- "$f" "$real/$name"; then
		term_close "$name is there already; the new file is ${f##*/}" "$YE"
		return
	fi
	file_kbh "$real/$name"
	printf '  %s✔ read back: %s files and folders, %s%s\n' "$GR" "$TGN" "$KBH" "$R"
	((TGN == n)) || printf '  %s(%s when it was measured: the volume is in use)%s\n' "$YE" "$n" "$R"
	term_close "backed up to $shown" "$GR"
}

file_kbh() { # file -> KBH, its size
	local b
	b=$(wc -c <"$1" 2>/dev/null)
	kb_human $(((${b//[!0-9]/} + 1023) / 1024))
}

do_vol_restore() { # U on volumes : into a new one; an existing one is replaced
	local f v def was made=0 l
	action_busy && return
	term_open "Restore a volume"
	if ! helper_ok; then
		term_close "the helper image is not here" "$RE"
		return
	fi
	printf '  Choose the .tar.gz to restore from.\n'
	if ! pick_file f "$PWD" '*.tar.gz'; then
		term_close "nothing restored"
		return
	fi
	act_status "checking the file…"
	if ! tgz_read "$f"; then
		term_close "it is damaged, or no .tar.gz" "$RE"
		return
	elif LC_ALL=C grep -qE '^/|(^|/)\.\.(/|$)' "$BG_DIR/tgz"; then
		printf '  %sIt holds paths that lead out of the volume (/… or ..).%s\n' "$RE" "$R"
		term_close "nothing restored: not a backup of a volume" "$RE"
		return
	fi
	file_kbh "$f"
	printf '  %s files and folders, %s packed. At the top:\n' "$TGN" "$KBH"
	LC_ALL=C awk '{ sub(/^\.\//, ""); sub(/\/.*/, "") } $0 != "" && $0 != "." && !s[$0]++ && ++n <= 200' "$BG_DIR/tgz" |
		while IFS= read -r l; do
			ctl_clean l "$l"
			printf '    %s\n' "$l"
		done | act_list
	def=${f##*/}
	def=${def%.tar.gz}
	[[ $def =~ ^(.+)-[0-9]{8}-[0-9]{6}$ ]] && def=${BASH_REMATCH[1]}
	def=${def//[!a-zA-Z0-9_.-]/_}
	vol_there "$def"
	[[ $VT == no ]] || def+="-restored"
	printf '\n'
	ask v "  restore into the volume " "$def"
	if ! name_ok "$v"; then
		term_close "no volume can have that name" "$RE"
		return
	fi
	vol_there "$v"
	was=$VT
	if [[ $was == unknown ]] || ! vol_users "$v"; then
		term_close "the engine did not say what uses $v — nothing was done" "$RE"
		return
	elif [[ -n $VU_RUN ]]; then
		printf '\n  %sRunning containers use %s: %s. Stop them first.%s\n' "$RE" "$v" "$VU_RUN" "$R"
		term_close "$v is in use — nothing was done" "$YE"
		return
	fi
	printf '\n'
	if [[ $was == yes ]]; then
		printf '  %s%s exists. Everything in it is deleted and replaced by the backup.%s\n' "$YE" "$v" "$R"
		[[ -n $VU_OFF ]] && printf '  Stopped containers that use it: %s\n' "$VU_OFF"
		printf '  To keep what it holds now, back it up first (B).\n\n'
	fi
	if ! confirm_yes "  Restore into $v? [y/N] "; then
		term_close "nothing restored"
		return
	fi
	if [[ $was == yes ]]; then
		ask_name l "  type the volume's name to replace its content: " "$v"
		if [[ $l != "$v" ]]; then
			term_close "not confirmed — nothing was done" "$YE"
			return
		fi
	fi
	# The questions may have been open for a while.
	vol_there "$v"
	if [[ $VT != "$was" ]] || ! vol_users "$v" || [[ -n $VU_RUN ]]; then
		term_close "$v changed meanwhile, or is in use now — nothing was done" "$YE"
		return
	fi
	printf '\n'
	if [[ $was == no ]]; then
		if ! run_shown dk volume create "$v"; then
			term_close "the volume could not be made" "$RE"
			return
		fi
		[[ -n $GATE ]] || made=1
		printf '\n'
	fi
	if ! run_shown vol_untar "$v" "$f"; then
		if ((made)); then
			run_shown dk volume rm "$v"
			term_close "the restore failed — the new volume was removed again" "$RE"
		else
			term_close "the restore failed" "$RE"
		fi
		return
	elif [[ -n $GATE ]]; then
		term_close
		return
	fi
	act_status "counting…"
	read -r _ l < <(vol_run ro "$v" "$VOL_SIZE" </dev/null 2>/dev/null)
	if [[ $l == "$TGN" ]]; then
		printf '  %s✔ %s files and folders are in it%s\n' "$GR" "$l" "$R"
		term_close "restored into $v" "$GR"
	else
		printf '  %sThe file has %s entries, the volume %s now: look at it (f).%s\n' "$YE" "$TGN" "${l:-?}" "$R"
		term_close "restored into $v, but the numbers differ" "$YE"
	fi
}

# --- Networks: who is in them -------------------------------------------------------
mem_live() { # form hook of do_member: only the field of the chosen direction
	local o=0
	[[ $dir == connect ]] && o=1
	form_off away $o
	form_off new $((1 - o))
	form_off alias $((1 - o))
}

mem_check() { # form check of do_member
	if [[ $dir == connect && -n $alias && ! $alias =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]]; then
		form_bad alias "one name: letters, digits, _ . -"
		return 1
	elif [[ $dir == connect && -z $new ]] || [[ $dir != connect && -z $away ]]; then
		form_bad dir "there is nothing to ${dir} here"
		return 1
	fi
}

do_member() { # m on networks and containers : docker network connect / disconnect
	local dir="" new="" away="" alias="" i in="" out="" c n run nets l cnt
	action_busy && return
	if ((SHEET == 0)); then
		c=${C_NAME[$GI]}
		term_open "Networks of $c"
		for ((i = 0; i < ${#N_NAME[@]}; i++)); do
			n=${N_NAME[$i]}
			if has_item "${C_NETS[$GI]}" "$n"; then
				in+="${in:+|}$n"
			elif [[ $n != host && $n != none ]]; then
				out+="${out:+|}$n"
			fi
		done
		l=network
	else
		n=${N_NAME[$GI]}
		case $n in host | none)
			toast "$n is no network one can join or leave" "$YE"
			return
			;;
		esac
		term_open "Members of $n"
		for ((i = 0; i < ${#C_NAME[@]}; i++)); do
			if has_item "${C_NETS[$i]}" "$n"; then in+="${in:+|}${C_NAME[$i]}"; else out+="${out:+|}${C_NAME[$i]}"; fi
		done
		l=container
	fi
	form_new
	form_add dir action pick "" "" "connect|disconnect"
	form_add new "$l" pick "" "←→ choose" "$out"
	form_add alias "also known as" text "" "one more name for it in that network; may stay empty"
	form_add away "$l" pick "" "←→ choose" "$in"
	if ! form_run "Go on" mem_check mem_live; then
		term_close "nothing changed"
		return
	fi
	[[ $dir == connect ]] && away=$new
	if [[ $l == network ]]; then n=$away; else c=$away; fi
	if ! nets=$(ut_tmo 30 dk inspect --format '{{.State.Running}}|{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$c" 2>/dev/null); then
		term_close "$c could not be read" "$RE"
		return
	fi
	nets=${nets%$'\r'}
	run=${nets%%|*} nets=${nets#*|}
	set -- $nets
	cnt=$#
	printf '  container : %s (%s)\n  networks  : %s\n\n' "$c" "$([[ $run == true ]] && echo running || echo "not running")" "${nets:-none}"
	local -a args=(network "$dir")
	if [[ $dir == connect ]]; then
		[[ -n $alias ]] && args+=(--alias "$alias")
		printf '  It can then reach the members of %s, and they can reach it.\n\n' "$n"
		l="Connect $c to $n?"
	else
		printf '  Open connections through %s break. Published ports stop when they went through it.\n\n' "$n"
		l="Take $c out of $n?"
	fi
	if ! confirm_yes "  $l [y/N] "; then
		term_close "nothing changed"
		return
	fi
	if [[ $dir != connect && $run == true ]] && ((cnt <= 1)); then
		printf '  %sIt is the last network of a running container: nothing reaches it afterwards.%s\n' "$YE" "$R"
		ask_name l "  type the container's name to go on: " "$c"
		if [[ $l != "$c" ]]; then
			term_close "not confirmed — nothing was done" "$YE"
			return
		fi
	fi
	printf '\n'
	if run_shown dk "${args[@]}" "$n" "$c"; then term_close "$dir: $c, $n" "$GR"; else term_close "$dir failed" "$RE"; fi
}

# --- Events -------------------------------------------------------------------------
F_E='{{.Time}}|{{.Type}}|{{.Actor.ID}}|{{with index .Actor.Attributes "name"}}{{.}}{{end}}|{{with index .Actor.Attributes "exitCode"}}{{.}}{{end}}|{{.Action}}'

ev_show() { # problems|important|everything docker-events-args… : one line each, until it ends
	local w=$1 off t ty id nm ex ac c d
	shift
	off=$(date +%z)
	d=1
	[[ $off == -* ]] && d=-1
	off=$((d * (10#${off:1:2} * 3600 + 10#${off:3:2} * 60)))
	dk events --format "$F_E" "$@" | while IFS='|' read -r t ty id nm ex ac; do
		if [[ ! $t =~ ^[0-9]{9,11}$ ]]; then
			ctl_clean t "$t"
			printf '  %s\n' "$t"
			continue
		fi
		ac=${ac%$'\r'} c=$MU
		case $ac in
		oom | "health_status: unhealthy") c=$RE ;;
		die) if [[ $ex == 0 ]]; then c=$DI; else c=$RE; fi ;;
		kill | stop | pause | destroy | delete | remove | disconnect | untag) c=$YE ;;
		start | unpause | create | "health_status: healthy") c=$GR ;;
		esac
		case $w in
		problems) [[ $c == "$RE" ]] || continue ;;
		important) [[ $ac != exec_* && $ac != top ]] || continue ;;
		esac
		t=$((t + off))
		dt_to_iso $((t / 86400))
		[[ -n $ex && $ac == die ]] && ac+=" (exit $ex)"
		ctl_clean nm "${nm:-${id:0:12}}"
		ctl_clean ac "$ac"
		printf '  %s%s %02d:%02d:%02d%s  %-9s %s%s%s  %s\n' "$DI" "$DT" $((t % 86400 / 3600)) $((t % 3600 / 60)) $((t % 60)) "$R" \
			"$ty" "$c" "$ac" "$R" "$nm"
	done
}

ev_check() { # form check of do_events
	if [[ ! $since =~ ^[0-9]{1,4}[smh]$ ]]; then
		form_bad since "a time like 30s, 10m or 24h"
	elif [[ -n $only && ! $only =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]]; then
		form_bad only "the name or id of one container"
	else
		return 0
	fi
	return 1
}

do_events() { # W : what the engine reports, live
	need_engine || return
	action_busy && return
	local what only="" since
	local -a a=()
	((SHEET == 0)) && sel_gi && only=${C_NAME[$GI]}
	term_open "Events"
	form_new
	form_add what show pick important "problems: exits with an error, out of memory, unhealthy" "important|problems|everything"
	form_add only container text "$only" "empty = everything in the engine"
	form_add since "start with the last" text 1h "30s, 10m, 24h; the engine keeps only its newest 256 events"
	if ! form_run "Watch" ev_check; then
		term_close
		return
	fi
	a=(--since "$since")
	[[ -n $only ]] && a+=(--filter "container=$only")
	printf '  %slive · Ctrl-C to stop%s\n\n' "$DI" "$R"
	ev_show "$what" "${a[@]}"
	term_close "events closed"
}

# Counted for the detail pane, in the background: exits, out-of-memory kills and
# "unhealthy" per container. Health checks fill the engine's 256 places with their
# own exec events, so the time they cover is part of the answer.
ev_count() { # -> V|events|oldest|now, K|id|exits|oom|unhealthy|last exit code
	local now=${EPOCHSECONDS:-$(date +%s)}
	dk events --since 24h --until "$now" --format '{{.Time}}|{{.Type}}|{{.Actor.ID}}|{{with index .Actor.Attributes "exitCode"}}{{.}}{{end}}|{{.Action}}' 2>/dev/null |
		LC_ALL=C awk -F'|' -v now="$now" '
			NR == 1 { old = $1 }
			{ n++; sub(/\r$/, "", $5) }
			$2 != "container" { next }
			$5 == "die" { d[$3]++; x[$3] = $4; id[$3] = 1 }
			$5 == "oom" { o[$3]++; id[$3] = 1 }
			$5 == "health_status: unhealthy" { u[$3]++; id[$3] = 1 }
			END {
				if (n) print "V|" n "|" old "|" now
				for (i in id) print "K|" i "|" d[i] + 0 "|" o[i] + 0 "|" u[i] + 0 "|" x[i]
			}'
}

# --- Registry logins --------------------------------------------------------------------
# Only the names leave this function: the values beside them are secrets.
reg_list() { # -> L|registry|where its password is kept
	local f="${DOCKER_CONFIG:-${HOME:-}/.docker}/config.json"
	[[ -r $f ]] || return 0
	LC_ALL=C awk '
		{ s = s $0 "\n" }
		END {
			n = length(s); d = 0
			for (p = 1; p <= n; p++) {
				c = substr(s, p, 1)
				if (c == "\"") {
					v = ""
					for (q = p + 1; q <= n; q++) {
						h = substr(s, q, 1)
						if (h == "\\") { q++; v = v substr(s, q, 1); continue }
						if (h == "\"") break
						v = v h
					}
					p = q
					if (val) {
						if (d == 1 && key[1] == "credsStore") store = v
						else if (d == 2 && key[1] == "credHelpers") own[key[2]] = v
						else if (d == 3 && key[1] == "auths" && v != "" && key[3] != "email") has[key[2]] = 1
						val = 0
						continue
					}
					key[d] = v
					if (d == 2 && (key[1] == "auths" || key[1] == "credHelpers") && !(v in at)) { at[v] = 1; list[++m] = v }
				} else if (c == ":") val = 1
				else if (c == "{" || c == "[") { d++; val = 0; key[d] = "" }
				else if (c == "}" || c == "]") { d--; val = 0 }
				else if (c == ",") val = 0
			}
			for (i = 1; i <= m; i++) {
				r = list[i]
				if (r ~ /\/(access|refresh)-token$/) continue
				w = (r in own) ? "kept by docker-credential-" own[r] : store != "" ? "kept by docker-credential-" store : has[r] ? "readable in config.json" : ""
				if (w == "") continue
				if (r ~ /index\.docker\.io/) r = "docker.io"
				sub(/^https?:\/\//, "", r); gsub(/[|[:cntrl:]]/, "?", r); gsub(/[|[:cntrl:]]/, "?", w)
				print "L|" r "|" w
			}
			if (store != "") print "L||" store
		}' "$f"
}

reg_args() { # registry -> RA : docker takes Docker Hub as no name at all
	RA=()
	[[ $1 == docker.io ]] || RA=("$1")
}

reg_login() { # registry user : the password is in REG_PW, and reaches docker on stdin only
	reg_args "$1"
	printf '%s' "$REG_PW" | dk login --username "$2" --password-stdin ${RA[@]+"${RA[@]}"}
}

reg_logout() { # registry
	reg_args "$1"
	dk logout ${RA[@]+"${RA[@]}"}
}

reg_live() { # form hook of do_registry
	local o=0
	[[ $act == "log in" ]] || o=1
	form_off reg $o
	form_off user $o
	form_off REG_PW $o
	form_off gone $((1 - o))
}

reg_check() { # form check of do_registry
	if [[ $act != "log in" ]]; then
		[[ -n $gone ]] && return 0
		form_bad act "there is no login to end"
		return 1
	fi
	reg=${reg#http*://}
	reg=${reg%/}
	if [[ ! $reg =~ ^[A-Za-z0-9][A-Za-z0-9.:/_-]*$ ]]; then
		form_bad reg "a host like ghcr.io or registry.example.com:5000"
	elif [[ -z $user || $user == *[[:cntrl:]]* ]]; then
		form_bad user "the account there"
	elif [[ -z $REG_PW ]]; then
		form_bad REG_PW "a password or, better, an access token"
	else
		return 0
	fi
	return 1
}

do_registry() { # Enter on "Registry logins"
	local act reg="" user="" gone="" REG_PW="" i list="" t
	action_busy && return
	term_open "Registry logins"
	for ((i = 0; i < ${#REG_NAME[@]}; i++)); do list+="${list:+|}${REG_NAME[$i]}"; done
	form_new
	form_add act action pick "" "" "log in|log out"
	form_add reg registry text docker.io "ghcr.io, registry.example.com:5000, …"
	form_add user user text ""
	form_add REG_PW "password or token" secret "" "hidden; a token that may only do what you need is safer"
	form_add gone registry pick "" "←→ choose" "$list"
	[[ -n $REG_STORE ]] || form_note "Without a credential helper (credsStore) docker keeps the password in its config.json, readable for this account and root."
	if ! form_run "Go on" reg_check reg_live; then
		REG_PW=""
		term_close "nothing changed"
		return
	fi
	printf '\n'
	if [[ $act == "log in" ]]; then
		ctl_clean t "$user"
		if ! confirm_yes "  Log in to $reg as $t? [y/N] "; then
			REG_PW=""
			term_close "nothing changed"
			return
		fi
		printf '\n'
		run_shown reg_login "$reg" "$user"
		i=$?
		REG_PW=""
		if ((i == 0)); then term_close "logged in to $reg" "$GR"; else term_close "the login failed" "$RE"; fi
	else
		if ! confirm_yes "  Forget the login for $gone? [y/N] "; then
			term_close "nothing changed"
			return
		fi
		printf '\n'
		if run_shown reg_logout "$gone"; then term_close "logged out of $gone" "$GR"; else term_close "the logout failed" "$RE"; fi
	fi
}

# --- Swarm --------------------------------------------------------------------------------
# A node in a swarm has a network of swarm scope (ingress), which the scan reads
# anyway; only then these calls are made and sheet 07 exists.
swarm_scan() { # file prefix -> Y|error, W| a service, Q| a node, T| a task
	local d=$1 ids
	if ! dk service ls --format '{{.ID}}|{{.Name}}|{{.Mode}}|{{.Replicas}}|{{.Image}}|{{.Ports}}' >"$d.sv" 2>"$d.se"; then
		ids=""
		{ IFS= read -r ids <"$d.se"; } 2>/dev/null
		printf 'Y|%s\n' "${ids:-the services could not be read}"
		return 0
	fi
	dk node ls --format '{{.ID}}|{{.Hostname}}|{{.Status}}|{{.Availability}}|{{.ManagerStatus}}|{{.EngineVersion}}|{{.Self}}' >"$d.nd" 2>/dev/null &
	ids=$(cut -d'|' -f1 <"$d.sv")
	if [[ -n $ids ]]; then
		# shellcheck disable=SC2086
		dk service ps --no-trunc --format '{{.Name}}|{{.Node}}|{{.DesiredState}}|{{.CurrentState}}|{{.Error}}' $ids >"$d.tk" 2>/dev/null
	fi
	wait
	emit W "$d.sv"
	emit Q "$d.nd"
	emit T "$d.tk"
}

swarm_job() { # the same, for --check
	job_dir || return 0
	swarm_scan "$JD/k"
	[[ $JD == */dkm.* ]] && rm -rf -- "$JD"
	return 0
}

sw_tasks() { # service index -> TKL, lines for the pane, and TKE, the newest error
	local i s=${SV_NAME[$1]}
	TKL="" TKE=""
	for ((i = 0; i < ${#TK_NAME[@]}; i++)); do
		[[ ${TK_NAME[$i]%.*} == "$s" ]] || continue
		[[ -z $TKE && -n ${TK_ERR[$i]} ]] && TKE=${TK_ERR[$i]}
		[[ ${TK_WANT[$i]} == Running || ${TK_WANT[$i]} == Ready ]] || continue
		TKL+="${TKL:+$US}${TK_NAME[$i]##*.} ${TK_NODE[$i]} · ${TK_ST[$i]}"
	done
	return 0
}

det_swarm() { # sheet index
	local i=$1 n=${#SV_ID[@]}
	if ((i >= n)); then
		i=$((i - n))
		det_head "${ND_HOST[$i]}"
		det_field node "${ND_ID[$i]:0:12}${ND_SELF[$i]:+ · this one}"
		sw_node "$i"
		det_state "$SC" "${ND_ST[$i]}"
		det_field takes "${ND_AV[$i]}"
		det_field role "${ND_MGR[$i]:-worker}"
		det_field engine "${ND_VER[$i]}"
		cta_mark
		dl_cta "$SC" "${ND_ST[$i]}" "inspect"
		return
	fi
	det_head "${SV_NAME[$i]}"
	sw_code "${SV_RUN[$i]}" "${SV_WANT[$i]}"
	det_state "$SC" "${SV_RUN[$i]} of ${SV_WANT[$i]} running"
	det_field mode "${SV_MODE[$i]}"
	det_field image "${SV_IMG[$i]}"
	det_list ports "${SV_PORTS[$i]//\*:/}" ","
	sw_tasks "$i"
	det_list tasks "$TKL" "$US"
	[[ -n $TKE ]] && det_long "last error" "$TKE"
	cta_mark
	dl_cta "$SC" "${SV_RUN[$i]}/${SV_WANT[$i]}" "tasks"
	dl_keys "m|scale" "U|roll back" "L|logs" "v|raw JSON"
}

sw_code() { # running wanted -> SC
	if (($1 >= $2)); then SC=g; elif (($1 == 0)); then SC=r; else SC=y; fi
	(($2 == 0)) && SC=d
	return 0
}

sw_node() { # node index -> SC
	SC=g
	[[ ${ND_AV[$1]} == Active ]] || SC=y
	[[ ${ND_ST[$1]} == Ready ]] || SC=r
}

sw_sel() { # -> SI, the selected service ; 1 (and a toast) on a node
	sel_gi || return 1
	SI=$GI
	((GI < ${#SV_ID[@]})) && return 0
	toast "$1 works on a service" "$YE"
	return 1
}

do_sw_tasks() { # Enter on a service : its tasks with their history
	action_busy && return
	term_open "Tasks — ${SV_NAME[$SI]}"
	page dk service ps --no-trunc --format 'table {{.Name}}\t{{.Node}}\t{{.DesiredState}}\t{{.CurrentState}}\t{{.Error}}' "${SV_ID[$SI]}"
	term_close
}

F_SV='{{with .Spec.Mode.Replicated}}{{.Replicas}}{{end}}|{{.Spec.TaskTemplate.ContainerSpec.Image}}|{{with .PreviousSpec}}yes|{{with .Mode.Replicated}}{{.Replicas}}{{end}}|{{.TaskTemplate.ContainerSpec.Image}}{{end}}'
do_sw_scale() { # m on a service
	local nm=${SV_NAME[$SI]} id=${SV_ID[$SI]} n cur
	[[ ${SV_MODE[$SI]} == replicated ]] || {
		toast "$nm runs as ${SV_MODE[$SI]}: its number follows from the nodes" "$YE"
		return
	}
	action_busy && return
	term_open "Scale — $nm"
	cur=$(ut_tmo 30 dk service inspect --format "$F_SV" "$id" 2>/dev/null)
	cur=${cur%%|*}
	if [[ ! $cur =~ ^[0-9]{1,9}$ ]]; then
		term_close "$nm could not be read" "$RE"
		return
	fi
	printf '  %s of %s running\n\n' "${SV_RUN[$SI]}" "$cur"
	ask n "  how many should run " "$cur"
	if [[ ! $n =~ ^[0-9]{1,4}$ ]]; then
		term_close "that is no number — nothing changed" "$YE"
		return
	elif ((10#$n == cur)); then
		term_close "nothing changed"
		return
	fi
	n=$((10#$n))
	((n == 0)) && printf '  %sWith 0 the service is off.%s\n' "$YE" "$R"
	if ! confirm_yes "  Change $nm from $cur to $n? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	printf '\n'
	if run_shown dk service scale -d "$nm=$n"; then
		term_close "$nm goes to $n — r shows how far it is" "$GR"
	else
		term_close "scale failed" "$RE"
	fi
}

do_sw_rollback() { # U on a service
	local nm=${SV_NAME[$SI]} id=${SV_ID[$SI]} out now img prev pn pimg
	action_busy && return
	term_open "Roll back — $nm"
	if ! out=$(ut_tmo 30 dk service inspect --format "$F_SV" "$id" 2>/dev/null); then
		term_close "$nm could not be read" "$RE"
		return
	fi
	IFS='|' read -r now img prev pn pimg <<<"${out%$'\r'}"
	if [[ $prev != yes ]]; then
		term_close "$nm was not changed yet: there is nothing to go back to" "$YE"
		return
	fi
	ctl_clean img "${img%@*}"
	ctl_clean pimg "${pimg%@*}"
	printf '  now    : %s%s\n  before : %s%s\n\n' "$img" "${now:+ x $now}" "$pimg" "${pn:+ x $pn}"
	printf '  All settings of the service go back to those before its last change, the\n  environment and mounts too. A second rollback undoes this one.\n\n'
	if ! confirm_yes "  Roll $nm back? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	printf '\n'
	if run_shown dk service rollback -d "$nm"; then
		term_close "$nm goes back — r shows how far it is" "$GR"
	else
		term_close "rollback failed" "$RE"
	fi
}

# --- Limits and restart policy (docker update) -----------------------------------
size_b() { # "512m", "1.5g", "24.5MiB" -> SZB in bytes (units of 1024, as docker reads them)
	local n f u
	SZB=0
	[[ $1 =~ ^([0-9]{1,15})(\.([0-9]{1,9}))?\ ?([kKmMgGtT]?)([iI]?[bB])?$ ]] || return 1
	n=$((10#${BASH_REMATCH[1]}))
	f="${BASH_REMATCH[3]}000"
	case ${BASH_REMATCH[4]} in
	k | K) u=1024 ;;
	m | M) u=1048576 ;;
	g | G) u=1073741824 ;;
	t | T) u=1099511627776 ;;
	*) u=1 ;;
	esac
	((n <= 4503599627370496 / u)) || return 1
	SZB=$((n * u + 10#${f:0:3} * u / 1000))
}

b_human() { # bytes -> BH
	if (($1 < 0)); then
		BH=unlimited
	elif (($1 == 0)); then
		BH=none
	else
		kb_human $(($1 / 1024))
		BH=$KBH
	fi
}

cpu_text() { # nano-cpus -> CPT, e.g. 1.5
	local f
	if (($1 == 0)); then
		CPT=none
		return
	fi
	printf -v f '%09d' $(($1 % 1000000000))
	while [[ $f == *0 ]]; do f=${f%0}; done
	CPT="$(($1 / 1000000000))${f:+.$f}"
}

F_U='{{.State.Status}}|{{.State.Running}}|{{.HostConfig.AutoRemove}}|{{.HostConfig.RestartPolicy.Name}}|{{.HostConfig.RestartPolicy.MaximumRetryCount}}|{{.HostConfig.Memory}}|{{.HostConfig.MemorySwap}}|{{.HostConfig.NanoCpus}}|{{.HostConfig.CpuQuota}}|{{.HostConfig.CpuPeriod}}'
upd_read() { # id -> U_* as they are now; U_USE="" when the use is not known. 1: not readable
	local out v
	out=$(ut_tmo 30 dk inspect --format "$F_U" "$1" 2>&1) || {
		U_ERR=${out%%$'\n'*}
		return 1
	}
	U_RAW=${out%$'\r'}
	IFS='|' read -r U_ST U_RUN U_RM U_POL U_TRY U_MEM U_SWAP U_NANO U_QUO U_PER <<<"$U_RAW"
	for v in "$U_TRY" "$U_MEM" "${U_SWAP#-}" "$U_NANO" "${U_QUO#-}" "$U_PER"; do
		[[ $v =~ ^[0-9]{1,18}$ ]] && continue
		U_ERR="the answer of docker inspect was not understood"
		return 1
	done
	[[ -n $U_POL ]] || U_POL=no
	((U_PER > 0)) || U_PER=100000
	((U_QUO > 0)) && U_NANO=$((U_QUO * 1000000000 / U_PER)) # set as --cpu-quota: shown as CPUs too
	U_USE=""
	[[ $U_RUN == true ]] || return 0
	out=$(ut_tmo 30 dk stats --no-stream --format '{{.MemUsage}}' "$1" 2>/dev/null) || return 0
	out=${out%% /*}
	# 0B is docker's answer for "no numbers", never a running process.
	size_b "$out" && ((SZB > 0)) && U_USE=$((SZB + SZB / 1000)) # it was rounded
	return 0
}

upd_low() { # new limit -> UERR; 0 when it is too low, or cannot be shown not to be
	[[ $U_RUN == true ]] || return 1
	if [[ -n $U_USE ]]; then
		(($1 <= U_USE)) || return 1
		b_human "$U_USE"
		UERR="it uses $BH now: a limit below that is refused"
		return 0
	fi
	((U_MEM > 0 && $1 >= U_MEM)) && return 1
	UERR="its present memory use could not be read, so a lower limit is refused"
	return 0
}

upd_plan() { # form check: sees the form's variables -> UA (docker args), UL (lines), U_NEW
	local swap n was
	UA=() UL=() U_NEW=""
	if [[ $U_RM != true ]]; then
		n=$pol
		if [[ $pol == on-failure && -n $tries ]]; then
			[[ $tries =~ ^[0-9]{1,5}$ ]] || {
				form_bad tries "a number, or empty for no limit"
				return 1
			}
			((10#$tries > 0)) && n+=":$((10#$tries))"
		fi
		was=$U_POL
		((U_TRY > 0)) && was+=":$U_TRY"
		if [[ $n != "$was" ]]; then
			UA+=(--restart "$n")
			UL+=("restart policy|$was|$n")
		fi
	fi
	if [[ -n $mem ]]; then
		size_b "$mem" || {
			form_bad mem "a size like 512m or 1.5g"
			return 1
		}
		n=$SZB
		if ((n == 0)); then
			form_bad mem "docker update cannot take a limit away: that needs a new container"
			return 1
		elif ((n < 6291456)); then
			form_bad mem "the engine accepts no limit below 6m"
			return 1
		elif upd_low "$n"; then
			form_bad mem "$UERR"
			return 1
		fi
		if ((n != U_MEM)); then
			# memory-swap is the sum of both and must not be below the memory limit, so
			# it always moves along: unlimited stays so, no swap stays no swap, and
			# otherwise docker's own default of twice the memory, or the swap it had.
			if ((U_SWAP < 0)); then
				swap=-1
			elif ((U_MEM == 0 || U_SWAP == 2 * U_MEM || U_SWAP == 0)); then
				swap=$((2 * n))
			else
				swap=$((n + U_SWAP - U_MEM))
			fi
			UA+=(--memory "$n" --memory-swap "$swap")
			U_NEW=$n
			b_human "$U_MEM"
			was=$BH
			b_human "$n"
			UL+=("memory limit|$was|$BH")
			b_human "$U_SWAP"
			was=$BH
			b_human "$swap"
			[[ $was == "$BH" ]] || UL+=("memory + swap|$was|$BH")
		fi
	fi
	if [[ -n $cpu ]]; then
		[[ $cpu =~ ^([0-9]{1,4})(\.([0-9]{1,9}))?$ ]] || {
			form_bad cpu "a number of CPUs like 0.5 or 2"
			return 1
		}
		was="${BASH_REMATCH[3]}000000000"
		n=$((10#${BASH_REMATCH[1]} * 1000000000 + 10#${was:0:9}))
		if ((n < 10000000)); then
			form_bad cpu "at least 0.01 (docker update cannot take a limit away)"
			return 1
		fi
		if ((n != U_NANO)); then
			cpu_text "$U_NANO"
			was=$CPT
			cpu_text "$n"
			# A container started with --cpu-quota takes no --cpus.
			if ((U_QUO > 0)); then
				UA+=(--cpu-quota "$((n * U_PER / 1000000000))")
			else
				UA+=(--cpus "$CPT")
			fi
			UL+=("CPU limit|$was|$CPT")
		fi
	fi
	((${#UA[@]})) && return 0
	form_bad mem "nothing is changed yet"
	return 1
}

upd_live() { # the retry count belongs to one policy
	if [[ $pol == on-failure && $U_RM != true ]]; then form_off tries 0; else form_off tries 1; fi
}

do_update() { # E : restart policy, memory and CPU limit of the selected container
	need_engine || return
	((SHEET == 0)) || {
		not_here E "limits belong to containers"
		return
	}
	sel_gi || return
	action_busy && return
	local id=${C_FULL[$GI]} nm=${C_NAME[$GI]} pol tries mem cpu n raw l a b
	local -a UA=() UL=()
	term_open "Limits — $nm"
	act_status "reading the limits…"
	if ! upd_read "$id"; then
		ctl_clean n "$U_ERR"
		printf '  %s\n' "$n"
		term_close "could not read the limits of $nm" "$RE"
		return
	fi
	pol=$U_POL
	form_new
	if [[ $U_RM != true ]]; then # with --rm the engine takes no restart policy
		form_add pol "restart policy" pick "$U_POL" "when docker starts it again by itself" "no|on-failure|unless-stopped|always"
		n=""
		((U_TRY > 0)) && n=$U_TRY
		form_add tries "give up after" text "$n" "failed restarts; empty = never"
	fi
	b_human "$U_MEM"
	n="now: $BH"
	if [[ -n $U_USE ]]; then
		b_human "$U_USE"
		n+=", in use: $BH"
	elif [[ $U_RUN == true ]]; then
		n+=", in use: not known"
	fi
	form_add mem "memory limit" text "" "$n — e.g. 512m, 1.5g; empty = keep"
	cpu_text "$U_NANO"
	form_add cpu "CPU limit" text "" "now: $CPT — CPUs, e.g. 1.5; empty = keep"
	if ! form_run "Show the change" upd_plan upd_live; then
		term_close "nothing changed"
		return
	fi
	[[ $U_RM == true ]] && printf '  %sIt was started with --rm, so it has no restart policy.%s\n\n' "$DI" "$R"
	for l in "${UL[@]}"; do
		IFS='|' read -r n a b <<<"$l"
		printf '  %-16s %s -> %s%s%s\n' "$n" "$a" "$B" "$b" "$R"
	done
	printf '\n'
	raw=$U_RAW
	if ! confirm_yes "  Change $nm? [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "nothing changed"
		return
	fi
	# The question may have been open for a while: look again before the change.
	if ! upd_read "$id" || [[ ${U_RAW#*|*|} != "${raw#*|*|}" ]]; then
		printf '\n  %sThe container changed meanwhile: nothing was done.%s\n' "$YE" "$R"
		term_close "$nm changed meanwhile — try again" "$YE"
		return
	elif [[ -n $U_NEW ]] && upd_low "$U_NEW"; then
		printf '\n  %sNothing was done: %s.%s\n' "$YE" "$UERR" "$R"
		term_close "memory limit refused" "$YE"
		return
	fi
	printf '\n'
	if ! run_shown dk update "${UA[@]}" "$id"; then
		term_close "the engine refused the change" "$RE"
		return
	fi
	# A kernel without the cgroup controller drops a limit with a warning only.
	if [[ -n $GATE ]]; then
		term_close
	elif upd_read "$id" && { [[ -z $U_NEW ]] || ((U_MEM == U_NEW)); }; then
		term_close "$nm updated" "$GR"
	else
		printf '  %sThe engine said yes, but the new memory limit does not show up.%s\n' "$YE" "$R"
		term_close "the memory limit was not taken over" "$YE"
	fi
}

# --- Copying files in and out (docker cp) ----------------------------------------
CP_TAR=() # GNU tar escapes unusual names unless told not to
cp_norm() { # var absolute-path : without "//", "/./" and "..", as a plain text operation
	local _in=$2 _out="" _p
	while [[ -n $_in ]]; do
		_p=${_in%%/*}
		if [[ $_p == "$_in" ]]; then _in=""; else _in=${_in#*/}; fi
		case $_p in
		"" | .) ;;
		..) _out=${_out%/*} ;;
		*) _out+="/$_p" ;;
		esac
	done
	printf -v "$1" '%s' "${_out:-/}"
}

cp_look() { # id path -> CPK: file | dir | link | other | none | unknown, CPL (its listing), CPTO (link target)
	# The first entry of the archive `docker cp … -` sends: it needs no program in
	# the container, and works for a stopped one too.
	local line b=${2##*/} f=$BG_DIR/cp.err
	CPK=unknown CPL="" CPTO="" CPE=""
	if [[ $2 == / ]]; then
		CPK=dir
		return 0
	fi
	if ((${#CP_TAR[@]} == 0)); then
		CP_TAR=(tar)
		[[ $(tar --version 2>/dev/null) == *"GNU tar"* ]] && CP_TAR=(tar --quoting-style=literal)
	fi
	line=$(ut_tmo 30 dk cp -- "$1:$2" - 2>"$f" | head -c 20480 | "${CP_TAR[@]}" -tvf - 2>/dev/null | head -n 1)
	if [[ -z $line ]]; then
		CPE=$(<"$f")
		CPE=${CPE%%$'\n'*}
		[[ $CPE == *"Could not find the file"* || $CPE == *"no such file or directory"* ]] && CPK=none
		[[ -n $CPE ]] || CPE="no answer"
		return 0
	fi
	CPL=$line
	case $line in
	-*) CPK=file ;;
	d*) CPK=dir ;;
	l*)
		CPTO=${line#*" $b -> "}
		if [[ $CPTO != "$line" ]]; then CPK=link; else CPE="a link whose target could not be read"; fi
		;;
	*) CPK=other ;;
	esac
}

cp_resolve() { # id path -> CPP, the path behind the links, and CPK / CPL of it
	# docker.exe joins a relative link target with backslashes and then finds
	# nothing, so the links are followed here and docker gets the real path.
	local n=0
	cp_norm CPP "$2"
	while cp_look "$1" "$CPP" && [[ $CPK == link ]]; do
		n=$((n + 1))
		if ((n > 8)); then
			CPK=unknown CPE="too many links"
			return 0
		fi
		[[ $CPTO == /* ]] || CPTO="${CPP%/*}/$CPTO"
		cp_norm CPP "$CPTO"
	done
	return 0
}

cp_host() { # var path : as docker wants it (docker.exe knows no /c/…)
	local _h=$2
	if on_windows && command -v cygpath >/dev/null 2>&1; then _h=$(cygpath -m -- "$2"); fi
	printf -v "$1" '%s' "$_h"
}

copy_live() {
	if [[ $dir == out* ]]; then
		form_off dest 0
		form_off src 1
	else
		form_off dest 1
		form_off src 0
	fi
}

copy_check() { # form check of do_copy (sees its locals); sets real, src
	local p="/$cpath/"
	if [[ $cpath != /* ]]; then
		form_bad cpath "an absolute path, like /app/config.json"
		return 1
	elif [[ $p == */../* || $cpath == *[[:cntrl:]]* ]]; then
		form_bad cpath "write the path without .."
		return 1
	fi
	if [[ $dir == out* ]]; then
		cp_norm p "$cpath"
		if [[ $p == / ]]; then
			form_bad cpath "choose a file or folder, not the whole container"
			return 1
		fi
		pf_typed p "$dest" "$PWD"
		if ! pf_real real "$p"; then
			form_bad dest "no such folder on this machine"
			return 1
		elif [[ ! -w $real ]]; then
			form_bad dest "this folder is not writable"
			return 1
		fi
	elif [[ -n $src ]]; then
		pf_typed p "$src" "$PWD"
		if [[ ! -e $p ]]; then
			form_bad src "no such file or folder on this machine"
			return 1
		elif [[ ! -r $p ]]; then
			form_bad src "it cannot be read"
			return 1
		fi
	fi
	return 0
}

do_copy() { # y : docker cp for the selected container, either way
	need_engine || return
	((SHEET == 0)) || {
		not_here y "copying works on containers"
		return
	}
	sel_gi || return
	action_busy && return
	local id=${C_FULL[$GI]} nm=${C_NAME[$GI]} run=0 dir cpath dest src real=""
	[[ ${C_STATE[$GI]} == running ]] && run=1
	term_open "Copy files — $nm"
	if [[ -z $BG_DIR ]]; then
		term_close "no temporary folder can be made" "$RE"
		return
	fi
	form_new
	form_add dir direction pick "out of it" "out of the container, or into it" "out of it|into it"
	form_add cpath "in container" text "" "a file or folder; going in also a new name"
	form_add dest "folder here" text "$PWD" "the copy goes into this folder and nowhere else"
	form_add src "from here" text "" "a file or folder; empty = choose a file from a list"
	if ! form_run "Go on" copy_check copy_live; then
		term_close "copy cancelled"
		return
	fi
	printf '\n'
	if [[ $dir == out* ]]; then copy_out; else copy_in; fi
}

copy_size() { # -> CPB in bytes ("" = not known) and CPS, the text; the size of $CPP in the container
	local out rc
	CPB="" CPS="not known"
	act_status "measuring…"
	if ((run)) && out=$(ut_tmo 60 dk exec -u 0 "$id" du -sk "$CPP" 2>/dev/null); then
		out=${out%%[!0-9]*}
		[[ $out =~ ^[0-9]{1,15}$ ]] && CPB=$((out * 1024)) && kb_human "$out" && CPS="about $KBH" && return 0
	fi
	# Stopped, or an image without du: count what docker cp would send.
	out=$(
		set -o pipefail
		ut_tmo 60 dk cp -- "$id:$CPP" - 2>/dev/null | wc -c
	)
	rc=$?
	out=${out//[!0-9]/}
	[[ -n $out ]] || return 0
	kb_human $((out / 1024))
	if ((rc == 0)); then
		CPB=$out CPS=$KBH
		((out < 1024)) && CPS="$out bytes"
	else
		CPS="not known (more than $KBH)"
	fi
	return 0
}

copy_fail() { # text [color] : the reason on the screen, and the way back
	local t
	ctl_clean t "$1"
	printf '  %s%s%s\n' "${2:-$RE}" "$t" "$R"
	term_close "nothing copied" "${2:-$RE}"
}

copy_out() { # sees do_copy's locals
	local name stage host got="" f t d old ts free n=0 lk shown
	cp_norm name "$cpath"
	name=${name##*/}
	act_status "looking into the container…"
	cp_resolve "$id" "$cpath"
	case $CPK in
	none)
		copy_fail "$cpath is not in $nm"
		return
		;;
	unknown)
		copy_fail "$cpath could not be read: $CPE"
		return
		;;
	other)
		copy_fail "$cpath is neither a file nor a folder"
		return
		;;
	esac
	copy_size
	ctl_clean t "$cpath"
	cp_norm d "$cpath"
	[[ $CPP == "$d" ]] || ctl_clean t "$cpath (a link to $CPP)"
	ctl_clean shown "$real/$name"
	printf '  from : %s:%s (%s)\n  to   : %s\n  size : %s\n\n' "$nm" "$t" "$CPK" "$shown" "$CPS"
	free=$(df -Pk "$real" 2>/dev/null | awk 'NR == 2 { print $4 }')
	if [[ $free =~ ^[0-9]{1,15}$ && -n $CPB ]] && ((CPB / 1024 >= free)); then
		kb_human "$free"
		copy_fail "only $KBH is free there"
		return
	fi
	old=""
	if [[ -e $real/$name || -L $real/$name ]]; then
		t="a file"
		[[ -d $real/$name ]] && t="a folder"
		[[ -L $real/$name ]] && t="a link"
		now_text ts
		ts=${ts//[-:]/}
		old="$name.old-${ts/ /-}"
		if [[ -e $real/$old || -L $real/$old ]]; then
			copy_fail "$real/$old exists as well: try again in a moment"
			return
		fi
		ctl_clean d "$old"
		ctl_clean f "$name"
		printf '  %s%s exists there already (%s).%s\n' "$YE" "$f" "$t" "$R"
		confirm_yes "  Rename it to $d and put the copy in its place? [y/N] " || {
			copy_fail "cancelled — nothing copied." "$YE"
			return
		}
	else
		confirm_yes "  Copy it here? [y/N] " || {
			copy_fail "cancelled — nothing copied." "$DI"
			return
		}
	fi
	gate "docker cp $nm:$cpath $real/" || {
		term_close
		return
	}
	# Into an empty folder of our own first: whatever the container's files are
	# called or link to, nothing that exists here can be touched by the copy.
	stage=$(mktemp -d "$real/.toolbox-copy.XXXXXX") || {
		copy_fail "no folder can be made in $real"
		return
	}
	cp_host host "$stage"
	printf '\n  %scopied into a temporary folder there first, then moved to its place%s\n' "$DI" "$R"
	if ! run_shown dk cp -- "$id:$CPP" "$host/"; then
		rm -rf -- "$stage"
		term_close "the copy failed — nothing was kept" "$RE"
		return
	fi
	for f in "$stage"/* "$stage"/.[!.]* "$stage"/..?*; do
		[[ -e $f || -L $f ]] || continue
		n=$((n + 1)) got=$f
	done
	if ((n != 1)); then
		rm -rf -- "$stage"
		copy_fail "docker cp delivered $n entries instead of one: nothing was kept"
		return
	fi
	# A program that runs as its owner has no business leaving a container.
	n=$(find "$stage" -type f \( -perm -4000 -o -perm -2000 \) -exec chmod u-s,g-s {} \; -print 2>/dev/null | wc -l)
	n=${n//[!0-9]/}
	((n > 0)) && printf '  %sthe setuid / setgid bit was taken off %s file(s)%s\n' "$YE" "$n" "$R"
	local -a out=()
	while IFS= read -r -d '' lk; do
		t=$(readlink "$lk")
		copy_leaves "${lk#"$got"/}" "$t" || continue
		out+=("$lk")
	done < <(find "$got" -type l -print0 2>/dev/null)
	if ((${#out[@]})); then
		printf '  %s%s link(s) in the copy lead out of it:%s\n' "$YE" "${#out[@]}" "$R"
		for lk in "${out[@]}"; do
			ctl_clean t "$name/${lk#"$got"/} -> $(readlink "$lk")"
			printf '    %s\n' "$t"
		done | act_list
		if ! confirm_yes "  Keep these links? (no = leave them out) [y/N] "; then
			for lk in "${out[@]}"; do rm -f -- "$lk"; done
		fi
	fi
	if [[ -n $old ]]; then
		# Looked at again: the question may have been open for a while.
		if [[ -e $real/$old || -L $real/$old ]] || ! mv -- "$real/$name" "$real/$old"; then
			rm -rf -- "$stage"
			copy_fail "the old $name could not be renamed: nothing was changed"
			return
		fi
	elif [[ -e $real/$name || -L $real/$name ]]; then
		rm -rf -- "$stage"
		copy_fail "$name appeared there meanwhile: nothing was changed" "$YE"
		return
	fi
	if mv -- "$got" "$real/$name"; then
		rm -rf -- "$stage"
		printf '  %s✔ %s%s\n' "$GR" "$shown" "$R"
		term_close "copied $name to $real" "$GR"
	else
		[[ -n $old ]] && mv -- "$real/$old" "$real/$name"
		copy_fail "the copy could not be moved to its place; it is still in $stage"
	fi
}

copy_leaves() { # link-path-inside target : 0 when it leads out of the copied folder
	local p=$1 t=$2 depth=0
	[[ $t == /* || $t == [A-Za-z]:* ]] && return 0
	while [[ $p == */* ]]; do
		p=${p#*/}
		depth=$((depth + 1))
	done
	while [[ -n $t ]]; do
		p=${t%%/*}
		if [[ $p == "$t" ]]; then t=""; else t=${t#*/}; fi
		case $p in
		"" | .) ;;
		..)
			depth=$((depth - 1))
			((depth < 0)) && return 0
			;;
		*) depth=$((depth + 1)) ;;
		esac
	done
	return 1
}

copy_in() { # sees do_copy's locals
	local f base kind=file host size t target tk tl into="" a b
	if [[ -z $src ]]; then
		pick_file src "$PWD" || {
			term_close "copy cancelled"
			return
		}
	else
		pf_typed src "$src" "$PWD"
	fi
	if [[ -d $src ]]; then
		kind=dir
		pf_real src "$src"
	elif [[ -f $src ]]; then
		base=${src##*/}
		f=${src%/*}
		pf_real f "${f:-/}" && src=${f%/}/$base
	else
		copy_fail "only files and folders can be copied"
		return
	fi
	base=${src##*/}
	if [[ -z $base ]]; then
		copy_fail "not the whole disk"
		return
	fi
	act_status "looking into the container…"
	size=$(du -skH "$src" 2>/dev/null) # a link named here is followed, as docker cp -L does
	size=${size%%[!0-9]*}
	KBH="not known"
	[[ $size =~ ^[0-9]{1,15}$ ]] && kb_human "$size"
	size=$KBH
	# Where it lands: in the folder, or under the new name given.
	cp_resolve "$id" "$cpath"
	target=$CPP tk=$CPK tl=$CPL
	if [[ $tk == dir ]]; then
		into=$target
		target=${target%/}/$base
		cp_look "$id" "$target"
		tk=$CPK tl=$CPL
	elif [[ $tk == none ]]; then
		f=${target%/*}
		cp_resolve "$id" "${f:-/}"
		if [[ $CPK == none || $CPK == file ]]; then
			copy_fail "${f:-/} is not a folder in $nm"
			return
		elif [[ $cpath == */ ]]; then
			copy_fail "$cpath is not in $nm"
			return
		fi
		target=${CPP%/}/${target##*/}
	fi
	ctl_clean a "$src"
	ctl_clean b "$target"
	printf '  from     : %s (%s)\n  to       : %s:%s\n  size     : %s\n' "$a" "$kind" "$nm" "$b" "$size"
	case $tk in
	none) printf '  replaces : nothing, it is new there\n' ;;
	file | link | other)
		if [[ $kind == dir && $tk != link ]]; then
			copy_fail "a folder cannot replace the file $target"
			return
		fi
		ctl_clean t "$tl"
		printf '  %sreplaces : %s%s\n' "$YE" "$t" "$R"
		;;
	dir)
		if [[ $kind == file ]]; then
			copy_fail "$target is a folder: a file cannot replace it"
			return
		fi
		copy_same
		;;
	*)
		ctl_clean t "$CPE"
		printf '  %sreplaces : not known (%s)%s\n' "$YE" "$t" "$R"
		;;
	esac
	printf '  %sthe copy belongs to root in the container%s\n\n' "$DI" "$R"
	if ! confirm_yes "  Copy it into $nm? [y/N] "; then
		copy_fail "cancelled — nothing copied." "$DI"
		return
	fi
	cp_look "$id" "$target"
	if [[ $CPK != "$tk" || $CPL != "$tl" ]]; then
		copy_fail "$target changed meanwhile: nothing was done, try again" "$YE"
		return
	fi
	cp_host host "$src"
	printf '\n'
	if run_shown dk cp -L -- "$host" "$id:${into:-$target}"; then
		term_close "copied $base into $nm" "$GR"
	else
		term_close "the copy failed" "$RE"
	fi
}

copy_same() { # both are folders, so they are merged: which files of $target get replaced
	local l n rc
	act_status "comparing the two folders…"
	(
		set -o pipefail
		ut_tmo 60 dk cp -- "$id:$target" - 2>/dev/null | "${CP_TAR[@]}" -tf - 2>/dev/null | LC_ALL=C sort >"$BG_DIR/cp.there"
	)
	rc=$?
	(CDPATH='' cd -- "${src%/*}/" && find "./$base" 2>/dev/null) | sed 's/^\.\///' | LC_ALL=C sort >"$BG_DIR/cp.here"
	if ((rc != 0)) || [[ ! -s $BG_DIR/cp.there ]]; then
		printf '  %sreplaces : files with the same names (the folder could not be read in full)%s\n' "$YE" "$R"
		return
	fi
	LC_ALL=C comm -12 "$BG_DIR/cp.there" "$BG_DIR/cp.here" >"$BG_DIR/cp.same"
	n=$(wc -l <"$BG_DIR/cp.same")
	n=${n//[!0-9]/}
	if ((n == 0)); then
		printf '  replaces : nothing, the folder is there but shares no file name\n'
		return
	fi
	printf '  %sreplaces : %s file(s) in the folder that is there:%s\n' "$YE" "$n" "$R"
	while IFS= read -r l; do
		ctl_clean l "$l"
		printf '    %s\n' "$l"
	done <"$BG_DIR/cp.same" | act_list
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
	if ! run_ports "${args[@]}"; then
		term_close "run cancelled"
		return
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
		compose_go "$GI" down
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

# --- Prune preview -----------------------------------------------------------------
# Every prune first lists what the engine would remove. The rules are the
# engine's own (moby daemon/prune.go, images/ and containerd/ image_prune.go,
# volume/service): AGENTS.md "Prune preview" has them in words. The age limit is
# one fixed moment (PV_CUT), so nothing grows into the set while the question is
# open; the lists are read again after the yes all the same.
PV_KEY=()    # what goes, "kind name" each: compared between two readings
PV_ROW=()    # the same as shown text, "" = before a new heading
PV_NOTE=()   # what the list cannot say
PV_ERR=""
PV_OPEN=0    # a part could not be listed (build cache only)
PV_ALL=0     # the "all" variant
PV_VOLS=0    # system prune with volumes
PV_CUT=""    # only what is older than this (seconds since 1970)
API=0        # the minor number of the API both sides speak
K_ID=() K_REF=() K_VOLS=" "      # the containers that stay: image ids, image names, volumes
S_NAME=() S_NETS=()              # stopped containers that stay, and their networks

F_PC='{{.Name}}|{{.State.Status}}|{{.State.Running}}|{{.Created}}|{{.Image}}|{{.Config.Image}}|{{range .Mounts}}{{if eq .Type "volume"}}{{.Name}} {{end}}{{end}}|{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}'
F_PN='{{.Name}}|{{json .Created}}|{{len .Containers}}|{{.ConfigOnly}}|{{.Ingress}}|{{.Scope}}|{{.Driver}}'
F_PV='{{.Name}}|{{.Driver}}|{{len .Options}}|{{json .Labels}}'
F_PI='{{.Repository}}|{{.Tag}}|{{.Digest}}|{{.ID}}|{{.Size}}|{{.CreatedSince}}'
F_PB='{{range .BuildCache}}{{.ID}}|{{.InUse}}|{{.Shared}}|{{.CacheType}}|{{.Size}}|{{.LastUsedSince}}|{{.Description}}{{println}}{{end}}'

iso_epoch() { # RFC 3339 -> EP (seconds), EPF=1 when a fraction follows; 1 when not understood
	local o=0
	[[ $1 =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})(\.([0-9]+))?(Z|([+-])([0-9]{2}):([0-9]{2}))$ ]] || return 1
	local h=${BASH_REMATCH[2]} m=${BASH_REMATCH[3]} s=${BASH_REMATCH[4]} f=${BASH_REMATCH[6]}
	local g=${BASH_REMATCH[8]} oh=${BASH_REMATCH[9]:-0} om=${BASH_REMATCH[10]:-0}
	dt_from_iso "${BASH_REMATCH[1]}" || return 1
	o=$((10#$oh * 3600 + 10#$om * 60))
	[[ $g == - ]] && o=$((-o))
	EP=$((CIV * 86400 + 10#$h * 3600 + 10#$m * 60 + 10#$s - o))
	EPF=0
	[[ $f == *[1-9]* ]] && EPF=1
	return 0
}

pv_old() { # RFC 3339 : 0 when the age limit lets it go (an unreadable date goes: rather listed than missed)
	[[ -n $PV_CUT ]] || return 0
	iso_epoch "$1" || return 0
	((EP < PV_CUT || (EP == PV_CUT && EPF == 0)))
}

pv_start() { # name cmd... : run it in the background, output in a file of that name
	local n=$1
	shift
	rm -f -- "$BG_DIR/pv.$n.rc"
	(
		ut_tmo "${PV_TMO:-60}" "$@" >"$BG_DIR/pv.$n" 2>"$BG_DIR/pv.$n.err"
		printf '%s\n' "$?" >"$BG_DIR/pv.$n.rc"
	) &
}

pv_ok() { # name : did that command work? else PV_ERR
	local rc=1
	[[ -r $BG_DIR/pv.$1.rc ]] && read -r rc <"$BG_DIR/pv.$1.rc"
	[[ $rc == 0 ]] && return 0
	PV_ERR=""
	{ IFS= read -r PV_ERR <"$BG_DIR/pv.$1.err"; } 2>/dev/null
	PV_ERR="${PV_ERR%$'\r'}"
	[[ -n $PV_ERR ]] || PV_ERR="docker gave no answer (code $rc)"
	return 1
}

pv_ids() { # name -> PV_ID, the words of that output (ids and names hold no spaces)
	local l
	PV_ID=()
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		[[ -n $l ]] && PV_ID+=("$l")
	done <"$BG_DIR/pv.$1"
	return 0
}

api_read() { # -> API ; 1 when unknown
	local v
	API=0
	v=$(ut_tmo 30 dk version --format '{{.Client.APIVersion}}' 2>/dev/null)
	v=${v%$'\r'}
	[[ $v =~ ^1\.([0-9]{1,4})$ ]] || return 1
	API=$((10#${BASH_REMATCH[1]}))
}

pv_add() { # kind key text
	local t
	ctl_clean t "$3"
	PV_KEY+=("$1 $2")
	PV_ROW+=("    $t")
}

pv_head() { # label count
	local i=$((${#PV_ROW[@]} - $2))
	(($2)) || return 0
	PV_ROW=(${PV_ROW[@]+"${PV_ROW[@]:0:i}"} "  $1 ($2)" "${PV_ROW[@]:i}")
}

# What goes, for KIND: containers | images | volumes | networks | build | system.
pv_read() { # kind -> PV_KEY PV_ROW PV_NOTE PV_OPEN ; 1 with PV_ERR when it could not be read
	local k=$1 w=" $1 " n f
	PV_KEY=() PV_ROW=() PV_NOTE=() PV_OPEN=0 PV_ERR=""
	K_ID=() K_REF=() K_VOLS=" " S_NAME=() S_NETS=()
	if [[ $k == system ]]; then
		w=" containers images networks build "
		((PV_VOLS)) && w+="volumes "
	fi
	act_status "reading what would go…"
	pv_start ids dk ps -aq
	[[ $w == *" networks "* ]] && pv_start nets dk network ls -q --no-trunc
	if [[ $w == *" volumes "* ]]; then
		if [[ $k == system ]]; then pv_start vols dk volume ls -q; else pv_start vols dk volume ls -q --filter dangling=true; fi
	fi
	if [[ $w == *" images "* ]]; then
		pv_start img dk images --digests --no-trunc --format "$F_PI"
		pv_start dang dk images --digests --no-trunc --filter dangling=true --format "$F_PI"
		[[ -n $PV_CUT ]] && pv_start old dk images -a --digests --no-trunc --filter "until=$PV_CUT" --format "$F_PI"
		pv_start store dk info --format '{{json .DriverStatus}}'
	fi
	if [[ $k == build ]]; then
		pv_start du dk builder du --verbose
	elif [[ $k == system ]]; then
		PV_TMO=180 pv_start df dk system df -v --format "$F_PB"
	fi
	wait
	pv_ok ids || return 1
	pv_ids ids
	((${#PV_ID[@]})) && pv_start ctr dk inspect --format "$F_PC" "${PV_ID[@]}"
	n=${#PV_ID[@]}
	if [[ $w == *" networks "* ]]; then
		pv_ok nets || return 1
		pv_ids nets
		if ((${#PV_ID[@]})); then pv_start net dk network inspect --format "$F_PN" "${PV_ID[@]}"; else w=${w/ networks / }; fi
	fi
	if [[ $w == *" volumes "* ]]; then
		pv_ok vols || return 1
		pv_ids vols
		if ((${#PV_ID[@]})); then pv_start vol dk volume inspect --format "$F_PV" "${PV_ID[@]}"; else w=${w/ volumes / }; fi
	fi
	wait
	if ((n)); then
		pv_ok ctr || return 1
		pv_containers "$w"
	fi
	if [[ $w == *" networks "* ]]; then
		pv_ok net || return 1
		pv_networks
	fi
	if [[ $w == *" volumes "* ]]; then
		pv_ok vol || return 1
		pv_volumes
	fi
	if [[ $w == *" images "* ]]; then
		for f in img dang store; do pv_ok "$f" || return 1; done
		if [[ -n $PV_CUT ]] && ! pv_ok old; then pv_image_age || return 1; fi
		pv_images
	fi
	# An entry shared with an image is spared, but not once that image is gone.
	n=0
	[[ $k == system && " ${PV_KEY[*]-} " == *" image "* ]] && n=1
	[[ $w == *" build "* ]] && pv_build "$k" "$n"
	if pv_cfg_filter; then
		PV_NOTE+=("Your docker config.json has pruneFilters: docker may keep some of these.")
	fi
	return 0
}

pv_cfg_filter() { # the docker client adds the filters of its own config to every prune
	local f="${DOCKER_CONFIG:-${HOME:-}/.docker}/config.json" t
	[[ -r $f ]] || return 1
	t=$(<"$f")
	[[ $t == *'"pruneFilters"'* ]]
}

pv_containers() { # wanted kinds : container prune takes what is not running; the rest fills K_* and S_*
	local nm st run cr iid ref vols nets n=0
	while IFS='|' read -r nm st run cr iid ref vols nets; do
		nets=${nets%$'\r'}
		[[ -n $nm ]] || continue
		nm=${nm#/}
		if [[ $1 == *" containers "* && $run != true ]] && pv_old "$cr"; then
			pv_add container "$nm" "$nm  ·  $st  ·  $ref  ·  created ${cr:0:10}"
			n=$((n + 1))
			continue
		fi
		K_ID+=("$iid") K_REF+=("$ref") K_VOLS+="$vols "
		[[ $run == true ]] || { S_NAME+=("$nm") S_NETS+=(" $nets "); }
	done <"$BG_DIR/pv.ctr"
	pv_head "stopped containers" "$n"
}

pv_networks() { # no endpoint, so no RUNNING container; built-in ones stay
	local nm cr cnt only ing scope drv n=0 i who t
	while IFS='|' read -r nm cr cnt only ing scope drv; do
		drv=${drv%$'\r'}
		case $nm in "" | bridge | host | none | default) continue ;; esac
		[[ $nm == nat && $ENGINE_OS == windows* ]] && continue
		[[ $cnt == 0 && $only != true && $ing != true ]] || continue
		cr=${cr//\"/}
		pv_old "$cr" || continue
		who="" t="$nm  ·  $drv  ·  created ${cr:0:10}"
		for ((i = 0; i < ${#S_NAME[@]}; i++)); do
			[[ ${S_NETS[i]} == *" $nm "* ]] && who+="${who:+, }${S_NAME[i]}"
		done
		[[ -n $who ]] && t+="  ·  stopped $who needs it to start again"
		if [[ $scope == swarm ]]; then
			t+="  ·  only if no swarm service uses it"
		fi
		pv_add network "$nm" "$t"
		n=$((n + 1))
	done <"$BG_DIR/pv.net"
	pv_head "networks without a running container" "$n"
}

pv_volumes() { # local driver without options, unused; before API 1.42 named ones too
	local nm drv opts labs n=0 t anon
	while IFS='|' read -r nm drv opts labs; do
		[[ -n $nm && $drv == local && $opts == 0 ]] || continue
		[[ $K_VOLS == *" $nm "* ]] && continue
		anon=0
		[[ $labs == *'"com.docker.volume.anonymous"'* ]] && anon=1
		((anon || API < 42)) || ((PV_ALL && ! PV_VOLS)) || continue
		t="$nm  ·  "
		if ((anon)); then t+=anonymous; else t+="NAMED"; fi
		if [[ $labs == *'"com.docker.compose.project":"'* ]]; then
			labs=${labs#*'"com.docker.compose.project":"'}
			t+="  ·  project ${labs%%\"*}"
		fi
		pv_add volume "$nm" "$t"
		n=$((n + 1))
	done <"$BG_DIR/pv.vol"
	pv_head "volumes, their data is lost" "$n"
}

ref_norm() { # familiar name -> RN, the full one the engine sorts and compares by
	RN=$1
	case ${1%%/*} in
	"$1") RN="docker.io/library/$1" ;;
	*.* | *:* | localhost) ;;
	*) RN="docker.io/$1" ;;
	esac
}

pv_image_age() { # engines before API 1.43 cannot list images by age: compare the dates here
	local id cr
	local -a ids=()
	local seen=" "
	while IFS='|' read -r _ _ _ id _; do
		[[ -n $id && $seen != *" $id "* ]] || continue
		seen+="$id "
		ids+=("$id")
	done < <(cat "$BG_DIR/pv.img" "$BG_DIR/pv.dang")
	: >"$BG_DIR/pv.old"
	((${#ids[@]})) || return 0
	pv_start age dk image inspect --format '{{.Id}}|{{.Created}}' "${ids[@]}"
	wait
	pv_ok age || return 1
	while IFS='|' read -r id cr; do
		pv_old "${cr%$'\r'}" && printf '|||%s|\n' "$id"
	done <"$BG_DIR/pv.age" >"$BG_DIR/pv.old"
	return 0
}

pv_images() { # dangling ones; with "all" every name no container holds on to
	local c8=0 i j n repo tag dig id size age key names ok cand=" " oldn=" " oldi=" " uid=" " uref=" "
	local -a A_KEY=() A_ID=() A_NORM=() A_TXT=() ord=()
	[[ $(<"$BG_DIR/pv.store") == *io.containerd.snapshotter* ]] && c8=1
	# Both lists with "all": since docker 29 the plain one leaves dangling images
	# out, and -a would add the parents that the engine never prunes.
	((PV_ALL)) || : >"$BG_DIR/pv.img"
	# The age filter: by name and id, or by id alone (pv_image_age).
	if [[ -n $PV_CUT ]]; then
		while IFS='|' read -r repo tag dig id _; do
			if [[ -n $repo ]]; then oldn+="$repo|$tag|$dig|$id "; else oldi+="$id "; fi
		done <"$BG_DIR/pv.old"
	fi
	while IFS='|' read -r repo tag dig id size age; do
		[[ -n $id ]] || continue
		names="$repo|$tag|$dig|$id"
		if [[ $tag != "<none>" ]]; then
			key="$repo:$tag"
		elif [[ $repo != "<none>" && $dig != "<none>" ]]; then
			key="$repo@$dig"
		else
			key=$id
		fi
		for ((i = 0; i < ${#A_KEY[@]}; i++)); do [[ ${A_KEY[i]} == "$key" ]] && continue 2; done
		ok=1
		[[ -z $PV_CUT || $oldn == *" $names "* || $oldi == *" $id "* ]] || ok=0
		RN=$key
		[[ $key == "$id" ]] || ref_norm "$key"
		A_KEY+=("$key") A_ID+=("$id") A_NORM+=("$RN")
		if [[ $key == "$id" ]]; then key="<none> ${id:7:12}"; fi
		A_TXT+=("$key  ·  $size  ·  ${age%$'\r'}")
		((ok)) && cand+="$((${#A_KEY[@]} - 1)) "
	done < <(cat "$BG_DIR/pv.img" "$BG_DIR/pv.dang")
	n=${#A_KEY[@]}
	((n)) || return 0
	# Which images and names the staying containers use.
	for ((i = 0; i < ${#K_ID[@]}; i++)); do
		if ((c8)); then
			key="sha256:${K_REF[i]#sha256:}"
			[[ ${K_ID[i]} == "$key"* || ${K_REF[i]} == *"@${K_ID[i]}" ]] && uid+="${K_ID[i]} "
			ref_norm "${K_REF[i]}"
			key=${RN%%@*}
			if [[ $RN == *@* ]]; then
				uref+="$RN $key " # name:tag@digest keeps name:tag as well
			else
				[[ ${key##*/} == *:* ]] || key+=":latest"
				uref+="$key "
			fi
			uref+="${K_ID[i]} " # an untagged image in use
		else
			uid+="${K_ID[i]} "
		fi
	done
	while IFS= read -r i; do ord+=("${i##*$US}"); done < <(
		for ((i = 0; i < n; i++)); do printf '%s%s%s\n' "${A_NORM[i]}" "$US" "$i"; done | LC_ALL=C sort
	)
	local -a left=()
	for ((i = 0; i < n; i++)); do
		left[i]=0
		for ((j = 0; j < n; j++)); do
			[[ ${A_ID[i]} == "${A_ID[j]}" ]] || continue
			left[i]=$((left[i] + 1))
		done
	done
	j=0
	# In the order of their names an image's names go one by one; the last one
	# stays when a container uses the image.
	for i in ${ord[@]+"${ord[@]}"}; do
		[[ $cand == *" $i "* ]] || continue
		((c8)) && [[ $uref == *" ${A_NORM[i]} "* ]] && continue
		if ((left[i] > 1)); then
			for ((n = 0; n < ${#A_KEY[@]}; n++)); do [[ ${A_ID[n]} == "${A_ID[i]}" ]] && left[n]=$((left[n] - 1)); done
		elif [[ $uid == *" ${A_ID[i]} "* ]]; then
			continue
		fi
		key=""
		[[ $uid$uref == *" ${A_ID[i]} "* ]] && key="  ·  only this name, a container keeps the image"
		pv_add image "${A_KEY[i]}" "${A_TXT[i]}$key"
		j=$((j + 1))
	done
	pv_head "images" "$j"
	return 0
}

ago_min() { # "3 days ago" -> AGO, the most seconds that can mean (docker rounds down)
	local n=1 u=$1
	AGO=0
	[[ $1 =~ ([0-9]{1,6}) ]] && n=$((10#${BASH_REMATCH[1]}))
	case $u in
	*second*) AGO=$((n + 1)) ;;
	*minute*) AGO=$(((n + 1) * 60)) ;;
	*hour*) AGO=$(((n + 1) * 3600)) ;;
	*day*) AGO=$(((n + 1) * 86400)) ;;
	*week*) AGO=$(((n + 1) * 604800)) ;;
	*month*) AGO=$(((n + 1) * 2678400)) ;;
	*) AGO=999999999999 ;;
	esac
}

pv_build() { # kind images-go-too(0/1) : build cache, an upper bound
	local id use shr typ size last desc n kb src=df now line k v g any=0
	if [[ $1 == build ]]; then
		if pv_ok du; then
			src=du
			# Turn the "Key: value" blocks of buildx into the lines of F_PB.
			id="" use="" shr="" typ="" size="" last="" desc=""
			{
				while IFS= read -r line || [[ -n $line ]]; do
					line=${line%$'\r'}
					k=${line%%:*}
					v=${line#*:}
					v=${v#"${v%%[!$' \t']*}"}
					case $k in
					ID | Shared | "")
						[[ $k == Shared && $v != true && $v != false ]] && k="" # the totals
						if [[ $k != Shared && -n $id ]]; then
							printf '%s|%s|%s|%s|%s|%s|%s\n' "$id" "$use" "$shr" "$typ" "$size" "$last" "$desc"
							id="" use="" shr="" typ="" size="" last="" desc=""
						fi
						[[ $k == ID ]] && id=$v
						[[ $k == Shared ]] && shr=$v
						;;
					Reclaimable) if [[ $v == true ]]; then use=false; else use=true; fi ;;
					Size) size=$v ;;
					Type) typ=$v ;;
					"Last used") last=$v ;;
					Description) desc=$v ;;
					esac
				done <"$BG_DIR/pv.du"
				[[ -n $id ]] && printf '%s|%s|%s|%s|%s|%s|%s\n' "$id" "$use" "$shr" "$typ" "$size" "$last" "$desc"
			} >"$BG_DIR/pv.blk"
			src=blk
		else # no buildx: the engine's own cache
			PV_TMO=180 pv_start df dk system df -v --format "$F_PB"
			wait
		fi
	fi
	if [[ $src == df ]] && ! pv_ok df; then
		PV_OPEN=1
		PV_NOTE+=("The build cache could not be listed ($PV_ERR): docker decides what goes.")
		PV_ERR=""
		return 0
	fi
	now=${EPOCHSECONDS:-$(date +%s)}
	# Group 1: entries shared with an image. They stay unless that image goes.
	for g in 0 1; do
		((g && (PV_ALL || ! $2))) && break
		n=0 kb=0
		while IFS='|' read -r id use shr typ size last desc; do
			[[ -n $id && $use != true ]] || continue
			if ((PV_ALL == 0)); then
				[[ $typ != internal && $typ != frontend ]] || continue
				[[ $shr == true ]] && k=1 || k=0
				((k == g)) || continue
			fi
			if [[ -n $PV_CUT ]]; then
				ago_min "$last"
				((AGO >= now - PV_CUT)) || continue
			fi
			dk_kb "$size" && kb=$((kb + DKB))
			desc=${desc%$'\r'}
			pv_add build "$id" "$size  ·  ${last:-never used}  ·  ${typ:-cache}  ·  ${desc:-${id:0:12}}"
			n=$((n + 1))
		done <"$BG_DIR/pv.$src"
		((n)) || continue
		kb_human "$kb"
		k="build cache entries, at most $KBH"
		((g)) && k="build cache shared with images, goes only where the image goes too, at most $KBH"
		pv_head "$k" "$n"
		any=1
	done
	((any)) && PV_NOTE+=("Build cache: at most these. The engine keeps an entry that another one still needs${PV_CUT:+, and decides the age itself}.")
	return 0
}

pv_show() {
	local t h n=${#PV_KEY[@]}
	((n)) && for t in "${PV_ROW[@]}"; do printf '%s\n' "$t"; done | act_list
	for t in ${PV_NOTE[@]+"${PV_NOTE[@]}"}; do
		ctl_clean h "$t"
		printf '  %s%s%s\n' "$DI" "$h" "$R"
	done
	printf '\n'
}

prune_go() { # kind cmd... : list what goes, ask, look again, prune
	local kind=$1 seen="" open=0 k new n
	shift
	local -a args=("$@")
	if ! bg_dir || ! api_read; then
		printf '  %sThe engine could not be asked what would go, so nothing is removed.%s\n' "$RE" "$R"
		term_close "prune stopped: no answer from the engine" "$RE"
		return
	fi
	while :; do
		if ! pv_read "$kind"; then
			ctl_clean k "$PV_ERR"
			printf '  %sWhat would go could not be read, so nothing is removed:%s\n  %s\n' "$RE" "$R" "$k"
			term_close "prune stopped: the preview failed" "$RE"
			return
		fi
		n=${#PV_KEY[@]}
		new=0
		for k in ${PV_KEY[@]+"${PV_KEY[@]}"}; do
			[[ $seen == *"$US$k$US"* ]] || new=$((new + 1))
		done
		if ((n == 0 && ! PV_OPEN)); then
			printf '  Nothing to remove%s.\n' "${PV_CUT:+ that is old enough}"
			term_close "nothing to prune"
			return
		fi
		[[ -n $seen ]] && ((new == 0 && PV_OPEN <= open)) && break
		if [[ -n $seen ]]; then
			printf '\n  %sMore would go than the list said (%s new). Here it is again:%s\n\n' "$YE" "$new" "$R"
		else
			printf '  This goes:\n\n'
		fi
		pv_show
		if ((n)); then k="  Remove these $n? [y/N] "; else k="  Prune now? [y/N] "; fi
		if ! confirm_yes "$k"; then
			printf '  cancelled — nothing removed.\n'
			term_close "prune cancelled"
			return
		fi
		seen=$US open=$PV_OPEN
		for k in ${PV_KEY[@]+"${PV_KEY[@]}"}; do seen+="$k$US"; done
		act_status "looking again…"
	done
	if [[ -n $PV_CUT ]]; then
		# One fixed moment where the engine takes one; buildx and engines before
		# API 1.43 know only "N seconds ago", so that is counted now.
		if [[ $kind == build ]] || { [[ $kind == system ]] && ((API < 43)); }; then
			args+=(--filter "until=$((${EPOCHSECONDS:-$(date +%s)} - PV_CUT))s")
		else
			args+=(--filter "until=$PV_CUT")
		fi
	fi
	printf '\n'
	if run_shown "${args[@]}" -f; then term_close "pruned" "$GR"; else term_close "prune failed" "$RE"; fi
}

prune_run() { # kind title explanation all-question age(1/0) cmd...
	local kind=$1 title=$2 why=$3 q=$4 age=$5
	shift 5
	term_open "$title"
	printf '  %s\n\n' "$why"
	local -a args=("$@")
	PV_ALL=0 PV_VOLS=0 PV_CUT=""
	if [[ $kind == volumes ]]; then
		act_status "asking the engine…"
		if api_read && ((API < 42)); then
			q=""
			PV_ALL=1
			printf '  %sThis engine removes every unused volume, named ones too.%s\n\n' "$YE" "$R"
		fi
	fi
	if [[ -n $q ]] && GATE_READ=1 confirm_yes "  $q [y/N] "; then
		PV_ALL=1
		args+=(-a)
	fi
	if ((age)) && ! ask_age; then
		term_close "prune cancelled"
		return
	fi
	prune_go "$kind" "${args[@]}"
}

# Volume prune has no age filter in Docker (only labels), so it never asks.
prune_kind() { # containers | images | volumes | networks | build
	case $1 in
	containers) prune_run containers "Prune containers" "Removes stopped containers." "" 1 dk container prune ;;
	images) prune_run images "Prune images" "Removes dangling (untagged) images." \
		"Also remove every image no container uses?" 1 dk image prune ;;
	volumes) prune_run volumes "Prune volumes" "Removes unused anonymous volumes." \
		"Also remove unused NAMED volumes (their data is lost)?" 0 dk volume prune ;;
	networks) prune_run networks "Prune networks" "Removes networks no running container uses." "" 1 dk network prune ;;
	build) prune_run build "Prune build cache" "Removes dangling build cache." \
		"Remove ALL build cache, not only dangling?" 1 dk builder prune ;;
	esac
}

prune_system() {
	local -a args=(dk system prune)
	local q="unused anonymous volumes"
	PV_ALL=0 PV_VOLS=0 PV_CUT=""
	term_open "System prune"
	printf '  Removes stopped containers, unused networks, dangling images and\n  dangling build cache.\n\n'
	act_status "asking the engine…"
	api_read && ((API < 42)) && q="unused volumes, named ones too"
	GATE_READ=1 confirm_yes "  Also remove every unused image (not only dangling)? [y/N] " && args+=(-a) && PV_ALL=1
	if GATE_READ=1 confirm_yes "  Also remove $q (their data is lost)? [y/N] "; then
		args+=(--volumes)
		PV_VOLS=1
		# Docker rejects `until` together with --volumes.
		printf '  %s(no age filter: Docker does not allow one together with volumes)%s\n' "$DI" "$R"
	elif ! ask_age; then
		term_close "prune cancelled"
		return
	fi
	prune_go system "${args[@]}"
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
	elif ((i == n + 2)); then
		do_registry
		return
	fi
	case ${D_TYPE[$i]:-all} in
	Images) prune_kind images ;;
	Containers) prune_kind containers ;;
	"Local Volumes") prune_kind volumes ;;
	"Build Cache") prune_kind build ;;
	*) prune_system ;;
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
		if ((SHEET == 4)) && need_engine && sel_gi; then
			do_cf_edit
		elif ((SHEET == 0)) && need_engine && sel_gi; then
			do_shell "$GI"
		else
			not_here e "opens a shell in a container, edits the file of a project"
		fi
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
	KEY:y) do_copy ;;
	KEY:E) do_update ;;
	KEY:w) do_shell_as ;;
	KEY:n) do_rename ;;
	KEY:C) do_commit ;;
	KEY:P) do_push ;;
	KEY:T) do_scan ;;
	KEY:W) do_events ;;
	KEY:B)
		need_engine || return 0
		case $SHEET in
		1) do_save ;;
		2) sel_gi && do_vol_backup ;;
		*) not_here B "saves images and backs up volumes" ;;
		esac
		;;
	KEY:U)
		need_engine || return 0
		case $SHEET in
		1) do_load ;;
		2) do_vol_restore ;;
		4) sel_gi && do_cf_restore ;;
		6) sw_sel U && do_sw_rollback ;;
		*) not_here U "loads images, restores volumes and compose files" ;;
		esac
		;;
	KEY:f)
		need_engine || return 0
		case $SHEET in
		2) sel_gi && do_vol_browse ;;
		4) sel_gi && cf_view ;;
		*) not_here f "shows the files of a volume or a compose project" ;;
		esac
		;;
	KEY:m)
		need_engine || return 0
		case $SHEET in
		0 | 3) sel_gi && do_member ;;
		4) sel_gi && do_svc ;;
		6) sw_sel m && do_sw_scale ;;
		*) not_here m "networks of a container, members of a network, services" ;;
		esac
		;;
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

cli_prod() { # question : asked on a production machine only; elsewhere the verb itself is the yes
	((! PROD_ON)) || confirm_yes "  $1 [y/N] "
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
	start:*) toggle ;;
	stop:running | stop:restarting | stop:paused) cli_prod "Stop $n?" && toggle ;;
	stop:*) cli_same "$n is not running" ;;
	restart:*) cli_prod "Restart $n?" && restart ;;
	kill:running | kill:paused | kill:restarting) do_kill ;;
	kill:*) cli_same "$n is not running" ;;
	remove:*) do_remove ;;
	esac
}

# Is a stopped container of a compose project a service that should run, or a job
# that is done? Docker does not note who stopped it, so the signs decide; a stop
# without any sign (exit 0, no restart policy, no published port) counts as done.
F_PJ='{{$l := .Config.Labels}}{{printf "%s|%s|%s|%s|%d|%s|%d|%s" (index $l "com.docker.compose.project") (index $l "com.docker.compose.service") (index $l "com.docker.compose.oneoff") .State.Status .State.ExitCode .HostConfig.RestartPolicy.Name (len .HostConfig.PortBindings) (index $l "com.docker.compose.depends_on")}}'
PJ_AWK='
$1 == "" || tolower($3) == "true" { next } # "docker compose run" is always by hand
{
	n++; p[n] = $1; s[n] = $2; st[n] = $4; ec[n] = $5; rp[n] = $6; pub[n] = $7
	if (!($1 in run)) { run[$1] = 0; ord[++np] = $1 }
	if ($4 ~ /^(running|paused|restarting)$/) { run[$1]++; up[$1, $2] = 1 }
	m = split($8, d, ",") # "db:service_healthy:true,init:service_completed_successfully:false"
	for (i = 1; i <= m; i++) { split(d[i], c, ":"); need[$1, c[1], c[2]] = 1 }
}
END {
	for (i = 1; i <= n; i++) {
		if (st[i] !~ /^(exited|created)$/) continue
		k = p[i] SUBSEP s[i]; w = ""
		if (st[i] == "created") w = "was never started"
		else if (ec[i] == 130 || ec[i] == 137 || ec[i] == 143) w = "ended by a signal, exit " ec[i]
		else if (ec[i] != 0) { if (rp[i] ~ /^(always|unless-stopped)$/) w = "exit " ec[i] } # else the container says it itself
		else if ((k, "service_completed_successfully") in need) w = ""
		else if (rp[i] ~ /^(always|unless-stopped)$/) w = "stopped, although it restarts " (rp[i] == "always" ? "always" : "unless stopped")
		else if (k in up) w = "stopped, other copies of it run"
		else if ((k, "service_healthy") in need) w = "stopped, and others need it healthy"
		else if (pub[i]) w = "stopped, although it publishes a port"
		if (w != "") { bad[p[i]]++; t[p[i]] = t[p[i]] (t[p[i]] == "" ? "" : "; ") s[i] " " w }
	}
	for (i = 1; i <= np; i++) { q = ord[i]; print q "|" run[q] "|" bad[q] + 0 "|" t[q] }
}'

check_projects() { # ck_add for every compose project: partly down is a warning
	local i q r b t out
	local -a ids=()
	for ((i = 0; i < ${#C_ID[@]}; i++)); do [[ -n ${C_PROJ[$i]} ]] && ids+=("${C_ID[$i]:0:12}"); done
	((${#ids[@]})) || return 0
	# A container that went away meanwhile is an error, the others are still told.
	out=$(ut_tmo 30 dk inspect --format "$F_PJ" "${ids[@]}" 2>/dev/null | LC_ALL=C awk -F'|' "$PJ_AWK")
	[[ -n $out ]] || {
		ck_add unknown - "docker inspect gave no answer about the compose projects"
		return 0
	}
	while IFS='|' read -r q r b t; do
		if ((r && b)); then
			ck_add warn "project $q" "partly down: $t ($r running)"
		elif ((r)); then
			ck_add ok "project $q" "$r running"
		elif ((${#CK_ONLY[@]})); then ck_add crit "project $q" "nothing of it runs"; fi
	done <<<"$out"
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
	check_projects
	if ((SWARM)); then
		extra_apply <<EOF
$(swarm_job)
EOF
		# A worker cannot see the services; that is the managers' check then.
		[[ -n $SW_ERR && $SW_ERR != *anager* ]] && ck_add unknown swarm "$SW_ERR"
		for ((i = 0; i < ${#SV_ID[@]}; i++)); do
			sw_code "${SV_RUN[$i]}" "${SV_WANT[$i]}"
			s="${SV_RUN[$i]} of ${SV_WANT[$i]} running"
			case $SC in r) n=crit ;; y) n=warn ;; *) n=ok ;; esac
			ck_add "$n" "service ${SV_NAME[$i]}" "$s"
		done
		for ((i = 0; i < ${#ND_ID[@]}; i++)); do
			sw_node "$i"
			case $SC in r) n=crit ;; *) n=ok ;; esac
			ck_add "$n" "node ${ND_HOST[$i]}" "${ND_ST[$i]}, ${ND_AV[$i]}"
		done
	fi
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
$(extra_job "$NRUN" "$SWARM")
EOF
	js_val engine_version "$ENGINE_VER" platform "$ENGINE_OS" context "$CTX" compose_version "$COMPOSE_VER"
	js_table containers
	for ((i = 0; i < ${#C_ID[@]}; i++)); do
		ports_clean "${C_PORTS[$i]}"
		js_row name "${C_NAME[$i]}" id "${C_FULL[$i]}" state "${C_STATE[$i]}" status "${C_STATUS[$i]}" \
			image "${C_IMAGE[$i]}" ports "$PC" cpu "${C_CPU[$i]:-}" memory "${C_MEM[$i]:-}" \
			project "${C_PROJ[$i]}" service "${C_SVC[$i]}" networks "${C_NETS[$i]}" mounts "${C_MNT[$i]}" \
			command "${C_CMD[$i]}" health "${C_HLTH[$i]:-}"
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
	js_table registry_logins
	for ((i = 0; i < ${#REG_NAME[@]}; i++)); do js_row registry "${REG_NAME[$i]}" password "${REG_KIND[$i]}"; done
	js_table swarm_services
	for ((i = 0; i < ${#SV_ID[@]}; i++)); do
		js_row name "${SV_NAME[$i]}" mode "${SV_MODE[$i]}" running# "${SV_RUN[$i]}" wanted# "${SV_WANT[$i]}" \
			image "${SV_IMG[$i]}" ports "${SV_PORTS[$i]}"
	done
	js_table swarm_nodes
	for ((i = 0; i < ${#ND_ID[@]}; i++)); do
		js_row name "${ND_HOST[$i]}" state "${ND_ST[$i]}" availability "${ND_AV[$i]}" role "${ND_MGR[$i]:-worker}" \
			engine "${ND_VER[$i]}"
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
$(extra_job "$NRUN" "$SWARM")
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

	printf '\n  REGISTRY LOGINS (%s)\n' "${#REG_NAME[@]}"
	for ((i = 0; i < ${#REG_NAME[@]}; i++)); do
		cell a "${REG_NAME[$i]}" 36
		printf '  %s %s\n' "$a" "${REG_KIND[$i]}"
	done

	if ((SWARM)); then
		printf '\n  SWARM (%s services, %s nodes)%s\n' "${#SV_ID[@]}" "${#ND_ID[@]}" "${SW_ERR:+  $SW_ERR}"
		printf '  %-32s %-10s %-8s %s\n' SERVICE MODE RUNNING IMAGE
		for ((i = 0; i < ${#SV_ID[@]}; i++)); do
			cell a "${SV_NAME[$i]}" 32
			printf '  %s %-10s %-8s %s\n' "$a" "${SV_MODE[$i]}" "${SV_RUN[$i]}/${SV_WANT[$i]}" "${SV_IMG[$i]}"
		done
		printf '  %-32s %-10s %-8s %s\n' NODE STATE TAKES ROLE
		for ((i = 0; i < ${#ND_ID[@]}; i++)); do
			cell a "${ND_HOST[$i]}" 32
			printf '  %s %-10s %-8s %s\n' "$a" "${ND_ST[$i]}" "${ND_AV[$i]}" "${ND_MGR[$i]:-worker}"
		done
	fi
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
	pick_sudo # a compose file may belong to root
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
