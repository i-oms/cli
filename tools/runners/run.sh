#!/usr/bin/env bash
# ============================================================================
#  RUNNERS  (part of CLI TOOLBOX; shows the toolbox release version)
#  GitHub Actions self-hosted runners: create, run, watch and remove them.
#  Sheets 01 runners   02 github (registrations)   03 jobs   04 setup   05 queue
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  main action: start/stop · register · job log · setup row
#         i new runner (download, register, service)   I adopt a folder
#         t start/stop  R restart  U upgrade  S service on/off  L logs  v view
#         e edit .env  E labels  m runner group (Space / a mark several)
#         c clean work folder and tool cache   d remove   O a job on GitHub
#         r refresh  / find  ? help  s settings  q quit (toolbox: q b Q)
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#         --clean-idle    what the disk guard's schedule starts
#  Env    RUNNERS_HOME (~/actions-runners; root: /opt/actions-runners),
#         RUNNERS_{CONF,UNITS,TARGETS,CACHE,STATE}, GH_TOKEN / GITHUB_TOKEN, GH_HOST
#  Needs  curl + tar (unzip on Windows); gh or a token for the GitHub API.
#         Nothing contacts GitHub until you open sheet 02 or 05 or run an action.
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Runners needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
# This script's folder without forking (a `$(cd "$(dirname …)" && pwd)` costs
# two forks on every start, about a second each on a busy Windows host).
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

# Shared TUI runtime and data libraries, resolved from this script (never
# $PWD). A lone copy of this folder still prints its tables with --list.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
# prog_step/prog_total count the scan jobs for the busy bar; no-ops without lib/.
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }
# shellcheck source=../../lib/net.sh
[[ -r ${SCRIPT_DIR}/../../lib/net.sh ]] && . "${SCRIPT_DIR}/../../lib/net.sh"
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_nopc() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }
# UT_FLAT_AWK (the JSON flattener of the GitHub sheet; TUI paths only)
# shellcheck source=../../lib/util.sh
[[ -r ${SCRIPT_DIR}/../../lib/util.sh ]] && . "${SCRIPT_DIR}/../../lib/util.sh"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"

# shellcheck source=../../lib/sched.sh
[[ -r ${SCRIPT_DIR}/../../lib/sched.sh ]] && . "${SCRIPT_DIR}/../../lib/sched.sh"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."

# ============================================================================
#  Library-free core (rn_*): folders, .runner files, the scan, the GitHub API.
#  --list and --help run from a lone copy of this folder.
# ============================================================================
CONF_FILE=${RUNNERS_CONF:-${SCRIPT_DIR}/runners.conf}
TARGETS_FILE=${RUNNERS_TARGETS:-${SCRIPT_DIR}/targets.conf}
CACHE_DIR=${RUNNERS_CACHE:-${SCRIPT_DIR}/cache}
UNIT_DIR=${RUNNERS_UNITS:-/etc/systemd/system} # svc.sh writes actions.runner.*.service here
GH_DEFAULT_HOST=${GH_HOST:-github.com}

RN_OS=linux # linux | macos | windows (RUNNERS_OS overrides it, for tests)
case ${RUNNERS_OS:-${OSTYPE:-}} in
msys* | cygwin* | win32* | windows) RN_OS=windows ;;
darwin* | macos) RN_OS=macos ;;
esac
# Root on Linux sets runners up for another account, which cannot enter /root.
RN_OLD_HOME="" # where root's runners went before; still listed
if [[ -z ${RUNNERS_HOME:-} ]]; then
	RUNNERS_HOME=${HOME:-/}/actions-runners
	if [[ $RN_OS == linux ]] && ((${EUID:-1} == 0)); then
		RN_OLD_HOME=$RUNNERS_HOME
		RUNNERS_HOME=/opt/actions-runners
	fi
fi
rn_win() { [[ $RN_OS == windows ]]; }

# The parts of this tool in files of their own.
# shellcheck source=clean.sh
. "${SCRIPT_DIR}/clean.sh" || exit 1
# shellcheck source=hub.sh
. "${SCRIPT_DIR}/hub.sh" || exit 1
# shellcheck source=gitlab.sh
. "${SCRIPT_DIR}/gitlab.sh" || exit 1
# shellcheck source=upgrade.sh
. "${SCRIPT_DIR}/upgrade.sh" || exit 1

CFG_SCRIPT=config.sh RUN_SCRIPT=run.sh LISTENER=bin/Runner.Listener
if rn_win; then CFG_SCRIPT=config.cmd RUN_SCRIPT=run.cmd LISTENER=bin/Runner.Listener.exe; fi

rn_expand() { # path -> RP: ~ expanded, CR and a trailing slash dropped
	RP=${1%$'\r'}
	RP=${RP#"${RP%%[![:space:]]*}"}
	RP=${RP%"${RP##*[![:space:]]}"}
	case $RP in
	"~") RP=$HOME ;;
	"~/"*) RP=$HOME/${RP#"~/"} ;;
	esac
	[[ $RP == */ && $RP != / ]] && RP=${RP%/}
	return 0
}

# Runner folders: the adopted ones (runners.conf, one path per line), every
# folder in RUNNERS_HOME that holds the runner's config script, the folder of
# every systemd unit svc.sh installed (WorkingDirectory=, wherever it lives,
# e.g. /opt/actions-runners/runner-1) and the folder GitHub's own
# instructions use (~/actions-runner).
RN_DIRS=() RN_SRC=()
rn_add_dir() { # dir source
	local d
	for d in "${RN_DIRS[@]}"; do
		[[ $d == "$1" || $d -ef $1 ]] && return 0
	done
	RN_DIRS+=("$1")
	RN_SRC+=("$2")
}

rn_dirs() {
	local line d f
	RN_DIRS=() RN_SRC=()
	if [[ -r $CONF_FILE ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			rn_expand "$line"
			[[ -z $RP || $RP == \#* ]] && continue
			rn_add_dir "$RP" conf
		done <"$CONF_FILE"
	fi
	for f in "$RUNNERS_HOME" "$RN_OLD_HOME"; do
		[[ -n $f && -d $f ]] || continue
		for d in "$f"/*/; do
			d=${d%/}
			[[ -e $d/config.sh || -e $d/config.cmd ]] && rn_add_dir "$d" home
		done
	done
	if [[ $RN_OS == linux ]]; then
		for f in "$UNIT_DIR"/actions.runner.*.service; do
			[[ -r $f ]] || continue
			d=""
			while IFS= read -r line || [[ -n $line ]]; do
				line=${line%$'\r'}
				[[ $line == WorkingDirectory=* ]] && d=${line#WorkingDirectory=}
			done <"$f"
			[[ -n $d && -e $d/config.sh ]] && rn_add_dir "$d" unit
		done
	fi
	d=${HOME:-/}/actions-runner
	[[ -e $d/config.sh || -e $d/config.cmd ]] && rn_add_dir "$d" home
	return 0
}

rn_jget() { # json key -> JV: a top-level string / number / bool (key case ignored)
	local re="\"$2\"[[:space:]]*:[[:space:]]*(\"([^\"]*)\"|[^,}[:space:]]+)" nc=0 rc=1
	JV=""
	shopt -q nocasematch || {
		shopt -s nocasematch
		nc=1
	}
	if [[ $1 =~ $re ]]; then
		JV=${BASH_REMATCH[1]}
		if [[ $JV == \"* ]]; then JV=${BASH_REMATCH[2]}; elif [[ $JV == null ]]; then JV=""; fi
		JV=${JV//\\\//\/}
		rc=0
	fi
	((nc)) && shopt -u nocasematch
	return $rc
}

rn_read_runner() { # dir -> RJ_* from its .runner file; 1 when not configured
	local t
	RJ_NAME="" RJ_URL="" RJ_POOL="" RJ_WORK="" RJ_ID="" RJ_EPH=0 RJ_NOUPD=0
	[[ -r $1/.runner ]] || return 1
	t=$(<"$1/.runner")
	rn_jget "$t" agentName && RJ_NAME=$JV
	rn_jget "$t" gitHubUrl && RJ_URL=$JV
	rn_jget "$t" poolName && RJ_POOL=$JV
	rn_jget "$t" workFolder && RJ_WORK=$JV
	rn_jget "$t" agentId && RJ_ID=$JV
	rn_jget "$t" ephemeral && [[ $JV == [Tt]rue ]] && RJ_EPH=1
	rn_jget "$t" disableUpdate && [[ $JV == [Tt]rue ]] && RJ_NOUPD=1
	return 0
}

# A scope is where runners register: a repository, an organization or an
# enterprise. Accepts a URL, "owner/repo", "org" or "enterprises/name".
rn_scope() { # text -> SC_HOST SC_API SC_SHORT SC_URL SC_KIND; 1 when it is not one
	local s=$1 rest host=$GH_DEFAULT_HOST re='^[A-Za-z0-9._-]+$' a b
	SC_HOST="" SC_API="" SC_SHORT="" SC_URL="" SC_KIND=""
	s=${s%$'\r'}
	s=${s%/}
	s=${s%.git}
	case $s in
	http://* | https://*)
		rest=${s#*://}
		host=${rest%%/*}
		[[ $rest == */* ]] || return 1
		rest=${rest#*/}
		;;
	*) rest=$s ;;
	esac
	[[ $host =~ ^[A-Za-z0-9.-]+(:[0-9]+)?$ ]] || return 1
	a=${rest%%/*}
	b=""
	[[ $rest == */* ]] && b=${rest#*/}
	[[ $a =~ $re ]] || return 1
	if [[ $a == enterprises && -n $b ]]; then
		[[ $b =~ $re ]] || return 1
		SC_KIND=enterprises SC_API="enterprises/$b" SC_SHORT="ent:$b"
	elif [[ -z $b ]]; then
		SC_KIND=orgs SC_API="orgs/$a" SC_SHORT=$a
	else
		[[ $b =~ $re ]] || return 1
		SC_KIND=repos SC_API="repos/$a/$b" SC_SHORT="$a/$b"
	fi
	SC_HOST=$host
	SC_URL="https://$host/$rest"
	[[ $host == github.com ]] || SC_SHORT="$SC_SHORT@$host"
	return 0
}

rn_tmp() { # -> RT_DIR, a private scratch folder (one fork)
	RT_DIR=$(mktemp -d 2>/dev/null) && [[ -d $RT_DIR ]] && return 0
	RT_DIR=${TMPDIR:-/tmp}/cli-toolbox-runners.$$.$RANDOM
	mkdir -p "$RT_DIR" 2>/dev/null
}

# Jobs come from the runner's own diagnostic log: the listener writes
#   [… INFO Terminal] WRITE LINE: 2026-12-11 10:00:00Z: Running job: build
#   [… INFO Terminal] WRITE LINE: 2026-12-11 10:00:42Z: Job build completed with result: Succeeded
# Arguments are "idx=N" assignments followed by that runner's log files.
# Output: J|idx|start|end|result|job (result "running" while it is open).
# POSIX awk (gawk, mawk, busybox awk, BSD awk).
RN_JOBS_AWK='
function flush(   k, a) {
	if (open != "") { n++; rec[n] = cur "|" ostart "||running|" open; open = "" }
	a = n - 60; if (a < 0) a = 0
	for (k = a + 1; k <= n; k++) print "J|" rec[k]
	n = 0
}
function clean(s) { gsub(/[\001-\037\177]/, "?", s); gsub(/\|/, "!", s); return s }
{
	# idx is a number-like string: compare as text, or 0 equals "not set yet".
	if (!started || (idx "") != cur) { if (started) flush(); cur = idx ""; started = 1 }
	sub(/\r$/, "")
	if (match($0, /[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z: Running job: /)) {
		if (open != "") { n++; rec[n] = cur "|" ostart "||unknown|" open }
		ostart = substr($0, RSTART, 19)
		open = clean(substr($0, RSTART + RLENGTH))
		next
	}
	if (match($0, /[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z: Job /)) {
		t = substr($0, RSTART, 19)
		rest = substr($0, RSTART + RLENGTH)
		p = 0; q = 0
		while ((q = index(substr(rest, p + 1), " completed with result: ")) > 0) p += q
		if (p == 0) next
		name = clean(substr(rest, 1, p - 1))
		res = clean(substr(rest, p + 24))
		st = ""
		if (open == name) st = ostart
		else if (open != "") { n++; rec[n] = cur "|" ostart "||unknown|" open }
		open = ""
		n++; rec[n] = cur "|" st "|" t "|" res "|" name
	}
}
END { if (started) flush() }
'

# The local scan. One line per fact, `|`-separated (a `|` inside a value
# becomes `!`):
#   B|os|platform|home|github access (gh, token, none)
#   U|idx|dir|state|name|url|pool|work|agent id|ephemeral|service|service state|pid|busy (worker pid, 0 = idle)|version|source|wrapper pids
#       state: new (not registered) · running · stopped · broken (no config script)
#   J|idx|start|end|result|job        newest first
#   A| C| L|   the GitLab runners (gl_scan)
rn_scan() {
	local i d n=0 st name url pool work id eph svc svst pid busy ver wp plat arch gh=none
	local line p a lbl files f k
	local -a jargs=()
	rn_dirs
	rn_tmp
	n=${#RN_DIRS[@]}
	prog_total "$n"
	# Everything that starts a program runs side by side and is read after one
	# wait: a process start is the slow part, most of all on Windows.
	if rn_win; then
		arch=x64
		[[ ${PROCESSOR_ARCHITECTURE:-} == ARM64 ]] && arch=arm64
		plat=win-$arch
		((n)) && command -v powershell.exe >/dev/null 2>&1 &&
			powershell.exe -NoProfile -NonInteractive -Command \
				"Get-CimInstance Win32_Process -Filter \"Name like 'Runner.%'\" | ForEach-Object { \"\$(\$_.ProcessId)|\$(\$_.ExecutablePath)\" }" \
				>"$RT_DIR/ps" 2>/dev/null </dev/null &
	else
		uname -m >"$RT_DIR/arch" 2>/dev/null &
		if ((n)); then
			{ ps -eo pid=,args= 2>/dev/null || ps -o pid,args 2>/dev/null; } >"$RT_DIR/ps" &
		fi
		if [[ $RN_OS == macos ]] && ((n)); then launchctl list >"$RT_DIR/lc" 2>/dev/null & fi
	fi
	for ((i = 0; i < n; i++)); do
		d=${RN_DIRS[$i]}
		if rn_foreign "$d"; then
			# Read, not run: every scan would otherwise run another account's program.
			f=$d/bin/Runner.Listener.deps.json
			[[ -f $f && ! -L $f ]] && LC_ALL=C head -c 65536 "$f" 2>/dev/null |
				LC_ALL=C sed -n 's|.*"Runner.Listener/\([0-9][0-9.]*\)".*|\1|p' >"$RT_DIR/v$i" &
		else
			[[ -x $d/$LISTENER ]] && "$d/$LISTENER" --version >"$RT_DIR/v$i" 2>/dev/null </dev/null &
		fi
		if [[ -r $d/.service ]]; then
			svc=$(<"$d/.service")
			svc=${svc%$'\r'}
			case $RN_OS in
			linux) command -v systemctl >/dev/null 2>&1 && systemctl is-active -- "$svc" >"$RT_DIR/s$i" 2>/dev/null & ;;
			windows) nt_nopc sc.exe query "$svc" >"$RT_DIR/s$i" 2>&1 & ;;
			esac
		fi
	done
	wait
	if ! rn_win; then
		arch=$(<"$RT_DIR/arch") 2>/dev/null
		case $arch in
		x86_64 | amd64) arch=x64 ;;
		aarch64 | arm64) arch=arm64 ;;
		esac
		if [[ $RN_OS == macos ]]; then plat=osx-$arch; else plat=linux-$arch; fi
	fi
	if command -v gh >/dev/null 2>&1; then
		gh=gh
	elif [[ -n ${GH_TOKEN:-${GITHUB_TOKEN:-}} ]]; then
		gh=token
	fi
	printf 'B|%s|%s|%s|%s\n' "$RN_OS" "$plat" "${RUNNERS_HOME//|/!}" "$gh"

	for ((i = 0; i < n; i++)); do
		d=${RN_DIRS[$i]}
		st=stopped name="" url="" pool="" work="" id="" eph=0 svc="" svst="" pid="" busy=0 ver="" wp=""
		if [[ ! -e $d/config.sh && ! -e $d/config.cmd ]]; then
			st=broken
		elif rn_read_runner "$d"; then
			name=$RJ_NAME url=$RJ_URL pool=$RJ_POOL work=$RJ_WORK id=$RJ_ID eph=$RJ_EPH
		else
			st=new
		fi
		[[ -r $RT_DIR/v$i ]] && {
			IFS= read -r ver <"$RT_DIR/v$i"
			ver=${ver%$'\r'}
		}
		# Processes started from this folder: the listener, a worker (a job is
		# running) and, for a runner started by hand, the run.sh wrappers.
		if [[ -r $RT_DIR/ps && $st != broken ]]; then
			while IFS= read -r line || [[ -n $line ]]; do
				line=${line%$'\r'}
				if rn_win; then
					p=${line%%|*}
					a=${line#*|}
					case $a in
					*[\\/]bin[\\/]Runner.Listener.exe) [[ ${a%[\\/]bin[\\/]*} -ef $d ]] && pid=$p ;;
					*[\\/]bin[\\/]Runner.Worker.exe) [[ ${a%[\\/]bin[\\/]*} -ef $d ]] && busy=$p ;;
					esac
					continue
				fi
				line=${line#"${line%%[![:space:]]*}"}
				p=${line%%[[:space:]]*}
				a=${line#*[[:space:]]}
				# Not the version probes this scan started a moment ago.
				[[ $a == *" --version" ]] && continue
				case $a in
				*"$d/bin/Runner.Listener"*) pid=$p ;;
				*"$d/bin/Runner.Worker"*) busy=$p ;;
				*"$d/run.sh"* | *"$d/run-helper.sh"*) wp+="${wp:+ }$p" ;;
				esac
			done <"$RT_DIR/ps"
		fi
		if [[ -r $d/.service ]]; then
			svc=$(<"$d/.service")
			svc=${svc%$'\r'}
			svst=unknown
			case $RN_OS in
			linux)
				[[ -r $RT_DIR/s$i ]] && IFS= read -r svst <"$RT_DIR/s$i"
				[[ -n $svst ]] || svst=unknown
				;;
			macos)
				lbl=${svc##*/}
				lbl=${lbl%.plist}
				svst=missing
				if [[ -r $RT_DIR/lc ]]; then
					while IFS= read -r line; do
						[[ $line == *[[:space:]]"$lbl" ]] || continue
						svst=inactive
						[[ ${line%%[[:space:]]*} == [0-9]* ]] && svst=active
						break
					done <"$RT_DIR/lc"
				fi
				;;
			windows)
				if [[ -r $RT_DIR/s$i ]]; then
					f=$(<"$RT_DIR/s$i")
					case $f in
					*RUNNING*) svst=active ;;
					*STOPPED*) svst=inactive ;;
					*1060*) svst=missing ;;
					*PENDING*) svst=changing ;;
					esac
				fi
				;;
			esac
		fi
		if [[ $st == stopped ]]; then
			if [[ -n $pid || $svst == active ]]; then st=running; fi
		fi
		printf 'U|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$i" "${d//|/!}" "$st" "${name//|/!}" \
			"${url//|/!}" "${pool//|/!}" "${work//|/!}" "$id" "$eph" "${svc//|/!}" "$svst" "$pid" "$busy" \
			"${ver//|/!}" "${RN_SRC[$i]}" "$wp"
		# The newest four listener logs (the names sort by time).
		files=("$d"/_diag/Runner_*.log)
		if [[ -e ${files[0]} ]]; then
			k=$((${#files[@]} - 4))
			((k < 0)) && k=0
			jargs+=("idx=$i" "${files[@]:$k}")
		fi
		prog_step
	done
	if ((${#jargs[@]})); then
		LC_ALL=C awk "$RN_JOBS_AWK" "${jargs[@]}" 2>/dev/null >"$RT_DIR/jobs"
		# Newest first: an open job sorts by its start, a finished one by its end.
		LC_ALL=C awk -F'|' '{ k = $4; if (k == "") k = $3; print k "\t" $0 }' "$RT_DIR/jobs" |
			LC_ALL=C sort -r | LC_ALL=C cut -f2- | LC_ALL=C awk 'NR <= 300'
	fi
	gl_scan
	rm -rf "$RT_DIR"
	return 0
}

# Folder sizes take a walk over every work folder, so they are a job of
# their own: Z|idx|runner KB|work KB|volume % used|free KB   T|idx|KB|kind|name
# (an entry of the work folder)   C|cache KB   K|… the disk guard (gd_job)
rn_sizes() { # "idx|dir|workdir"...
	local e i d w kb p n
	local -a all=() works=()
	rn_tmp
	prog_total "$#"
	for e in "$@"; do
		IFS='|' read -r i d w <<<"$e"
		all+=("$d")
		[[ -d $w ]] || continue
		for p in "$w"/* "$w"/.[!.]*; do [[ -e $p && ! -L $p ]] && works+=("$p"); done
	done
	((${#all[@]})) && du -sk "${all[@]}" >"$RT_DIR/a" 2>/dev/null &
	((${#works[@]})) && du -sk "${works[@]}" >"$RT_DIR/w" 2>/dev/null &
	[[ -d $CACHE_DIR ]] && du -sk "$CACHE_DIR" >"$RT_DIR/c" 2>/dev/null &
	wait
	for e in "$@"; do
		IFS='|' read -r i d w <<<"$e"
		local ka="" kw=""
		if [[ -r $RT_DIR/a ]]; then
			while IFS=$'\t' read -r kb p; do [[ $p == "$d" ]] && ka=$kb; done <"$RT_DIR/a"
		fi
		WD_PCT="" WD_FREE=""
		if [[ -d $w ]]; then
			kw=0
			if [[ -r $RT_DIR/w ]]; then
				while IFS=$'\t' read -r kb p; do
					n=${p#"$w"/}
					[[ $p != "$n" && $n != */* && $kb =~ ^[0-9]+$ ]] || continue
					kw=$((kw + kb))
					wk_kind "$w" "$n"
					printf 'T|%s|%s|%s|%s\n' "$i" "$kb" "$WKK" "${n//[|[:cntrl:]]/?}"
				done <"$RT_DIR/w"
			fi
			wk_df "$w"
		fi
		printf 'Z|%s|%s|%s|%s|%s\n' "$i" "$ka" "$kw" "$WD_PCT" "$WD_FREE"
		prog_step
	done
	kb=0
	[[ -r $RT_DIR/c ]] && IFS=$'\t' read -r kb p <"$RT_DIR/c"
	printf 'C|%s\n' "${kb:-0}"
	gd_job
	rm -rf "$RT_DIR"
}

# What a job was: the worker writes one log per job (8 MB pages, a page more
# for a long job) that starts with the whole job message, as indented JSON at
# Info level and secrets already masked by the runner:
#   [2026-12-11 10:00:02Z INFO Worker] Job message:
#    {
#     "jobId": "…", "jobDisplayName": "build", … "contextData": { "github": {
#       "t": 2, "d": [ { "k": "repository", "v": "acme/web" }, … ] } }
#   [… INFO StepsRunner] Processing step: DisplayName='Run make'
#   [… INFO StepsRunner] Step result: Succeeded   (or "Skipping step due to …")
#   [… INFO JobRunner] Job result after all job steps finish: Failed
# and the listener log "Worker finished for job <jobId>. Code: N".
# Arguments: "jf=<listed jobs file>" (J|k|runner|start|end), that file, then
# per runner "idx=N" and its Runner_*/Worker_* logs, oldest first. A job
# message belongs to the listed job of that runner whose run holds its time.
# Output: M|k|time|jobId|repository|workflow|run id|run number|attempt|ref|sha|event|actor|server|head ref|base ref|result
#         P|k|step|start|end|result      X|runner|jobId|exit code
# POSIX awk (gawk, mawk, busybox awk, BSD awk).
RN_META_AWK='
function clean(s) { gsub(/[\001-\037\177]/, "?", s); gsub(/\|/, "!", s); return s }
function jstr(s) {
	sub(/^[^:]*:[ \t]*"/, "", s); sub(/",?[ \t]*$/, "", s)
	gsub(/\\\\/, "\001", s); gsub(/\\"/, "\"", s); gsub(/\001/, "\\", s)
	return clean(s)
}
function sclose(res, t) {
	if (!sopen) return
	sopen = 0
	if (ns < 200) { ns++; S[ns] = sname "|" sstart "|" t "|" res }
}
function flush(   k, best, bs, bi) {
	if (!rec) return
	rec = 0
	best = ""; bs = ""; bi = 0
	for (k = 1; k <= nj; k++)
		if (ju[k] == cur && js[k] != "" && js[k] <= mt && (je[k] == "" || je[k] >= mt) && js[k] > bs) { bs = js[k]; best = jk[k]; bi = k }
	# A step still open: running while its job is, else the log ends there.
	if (bi && je[bi] == "") sclose("running", ""); else sclose("unknown", last)
	if (best != "") {
		print "M|" best "|" mt "|" jid "|" g["repository"] "|" g["workflow"] "|" g["run_id"] "|" g["run_number"] "|" \
			g["run_attempt"] "|" (g["ref_name"] != "" ? g["ref_name"] : g["ref"]) "|" g["sha"] "|" g["event_name"] "|" \
			g["actor"] "|" g["server_url"] "|" g["head_ref"] "|" g["base_ref"] "|" jres
		for (k = 1; k <= ns; k++) print "P|" best "|" S[k]
	}
	ns = 0; jid = ""; jres = ""
	for (k in g) delete g[k]
}
BEGIN {
	q1 = "\047"
	split("repository workflow run_id run_number run_attempt ref ref_name sha event_name actor server_url head_ref base_ref", w, " ")
	for (k in w) want[w[k]] = 1
}
FILENAME == jf {
	split($0, a, "|")
	if (a[1] == "J") { nj++; jk[nj] = a[2]; ju[nj] = a[3]; js[nj] = a[4]; je[nj] = a[5] }
	next
}
{
	if ((idx "") != cur) { flush(); cur = idx "" }
	sub(/\r$/, "")
	if (FILENAME != lastf) { lastf = FILENAME; lis = (FILENAME ~ /Runner_[^\/]*$/) }
	if (lis) {
		if ((p = index($0, "Worker finished for job ")) && (q = index($0, ". Code: "))) {
			id = substr($0, p + 24, q - p - 24); c = substr($0, q + 8)
			sub(/[^-0-9].*$/, "", c)
			if (c != "") print "X|" cur "|" clean(id) "|" c
		}
		next
	}
	if ($0 ~ /^\[[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z /) {
		t = substr($0, 2, 19); last = t; inj = 0
		if (index($0, "] Job message:")) { flush(); rec = 1; mt = t; inj = 1; dep = 0; gd = -1; next }
		if (!rec) next
		if ((p = index($0, "] Processing step: DisplayName=\047"))) {
			sclose("unknown", t)
			sname = substr($0, p + 32); sub(q1 "[ \t]*$", "", sname); sname = clean(sname)
			sstart = t; sopen = 1
		} else if (index($0, "] Skipping step due to condition evaluation.")) sclose("Skipped", t)
		else if ((p = index($0, "] Step result: "))) sclose(clean(substr($0, p + 15)), t)
		else if ((p = index($0, "] Job result after all job steps finish: "))) jres = clean(substr($0, p + 41))
		next
	}
	if (!inj) next
	# The JSON body: its depth from the brackets outside strings.
	d0 = dep; s = $0
	gsub(/\\\\/, "", s); gsub(/\\"/, "", s); gsub(/"[^"]*"/, "", s)
	o = gsub(/[[{]/, "", s); c = gsub(/[]}]/, "", s)
	dep = d0 + o - c
	if (d0 == 1) {
		if ($0 ~ /^[ \t]*"jobId":[ \t]*"/) jid = jstr($0)
	} else if (gd < 0 && gd != -2 && $0 ~ /^[ \t]*"github":[ \t]*\{/) {
		gd = d0
	} else if (gd >= 0 && d0 == gd + 2 && match($0, /"k":[ \t]*"[a-z_]+"/)) {
		# A pair on one line: { "k": "run_id", "v": "123" },
		k = substr($0, RSTART, RLENGTH); sub(/^"k":[ \t]*"/, "", k); sub(/"$/, "", k)
		if ((k in want) && (p = index($0, "\"v\":"))) {
			s = substr($0, p); sub(/[ \t]*\}[ \t,]*$/, "", s)
			if (s ~ /^"v":[ \t]*"/) g[k] = jstr(s)
		}
	} else if (gd >= 0 && d0 == gd + 3) {
		if ($0 ~ /^[ \t]*"k":[ \t]*"/) lk = jstr($0)
		else if ($0 ~ /^[ \t]*"v":[ \t]*"/ && (lk in want)) g[lk] = jstr($0)
	} else if (gd >= 0 && d0 == gd + 1 && match($0, /^[ \t]*"[a-z_]+":[ \t]*"/)) {
		k = $0; sub(/^[ \t]*"/, "", k); sub(/".*$/, "", k)
		if (k in want) g[k] = jstr($0)
	}
	if (gd >= 0 && dep <= gd) gd = -2
}
END { flush() }
'

# Every process as "pid ppid cpu% memKB", the cpu % measured now: two
# samples of each process's cpu time about a second apart. Linux reads
# /proc/<pid>/stat (utime + stime, fields 14-15, in CLK_TCK ticks; rss, field
# 24, in pages), Windows Win32_Process (user + kernel time in 100 ns,
# WorkingSetSize in bytes, the gap timed by PowerShell); elsewhere (macOS, a
# Linux without /proc) ps's own %cpu, on BSD a decaying one-minute average.
RN_PS_WIN='$a = @{}
Get-CimInstance Win32_Process | ForEach-Object { $a[$_.ProcessId] = $_.UserModeTime + $_.KernelModeTime }
$t0 = [datetime]::UtcNow
Start-Sleep -Milliseconds 1000
$p = Get-CimInstance Win32_Process
$dt = ([datetime]::UtcNow - $t0).TotalSeconds
$ic = [cultureinfo]::InvariantCulture
$p | ForEach-Object {
	$c = 0
	if ($a.ContainsKey($_.ProcessId)) { $c = ($_.UserModeTime + $_.KernelModeTime - $a[$_.ProcessId]) / ($dt * 100000) }
	if ($c -lt 0) { $c = 0 }
	[string]::Format($ic, "{0} {1} {2:F1} {3}", $_.ProcessId, $_.ParentProcessId, $c, [math]::Round($_.WorkingSetSize / 1024))
}'
rn_procs() {
	local tck pg
	if rn_win; then
		command -v powershell.exe >/dev/null 2>&1 &&
			powershell.exe -NoProfile -NonInteractive -Command "$RN_PS_WIN" </dev/null
		return
	fi
	if [[ $RN_OS == linux && -r /proc/self/stat ]]; then
		tck=$(getconf CLK_TCK 2>/dev/null)
		pg=$(getconf PAGESIZE 2>/dev/null)
		[[ $tck =~ ^[1-9][0-9]*$ ]] || tck=100
		[[ $pg =~ ^[1-9][0-9]*$ ]] || pg=4096
		rn_tmp
		# cat goes on past a process that ended between the glob and the read.
		cat /proc/[0-9]*/stat >"$RT_DIR/a" 2>/dev/null
		sleep 1
		cat /proc/[0-9]*/stat >"$RT_DIR/b" 2>/dev/null
		# The name (field 2) is in parentheses and may hold anything: the
		# fields after it start at the last ") ".
		LC_ALL=C awk -v t="$tck" -v pg="$pg" '
			{ p = $1; s = $0; sub(/^.*\) /, "", s); split(s, f, " ") }
			FILENAME == ARGV[1] { a[p] = f[12] + f[13]; next }
			{
				c = (p in a) ? (f[12] + f[13] - a[p]) * 100 / t : 0
				if (c < 0) c = 0
				printf "%s %s %.1f %d\n", p, f[2], c, f[22] * pg / 1024
			}' "$RT_DIR/a" "$RT_DIR/b"
		rm -rf "$RT_DIR"
		return
	fi
	ps -eo pid=,ppid=,pcpu=,rss=
}

# The worker logs of the listed jobs (RN_META_AWK), the folder each job's
# repository checks out into (_work/<repo>/, du -sk) and, while a job runs,
# the worker's process tree (rn_procs): L|runner|processes|cpu %|memory KB.
# Reads J_* from the shell that starts it.
# Arguments: "idx|runner dir|work dir|worker pid (0 = idle)"...
rn_meta() {
	local e i d w pid k f old stamp tag a b r
	local -a args=() files=() pids=() dus=() wd=() seen=()
	rn_tmp
	for ((k = 0; k < ${#J_U[@]}; k++)); do
		printf 'J|%s|%s|%s|%s\n' "$k" "${J_U[$k]}" "${J_START[$k]}" "${J_END[$k]}"
	done >"$RT_DIR/j"
	for e in "$@"; do
		IFS='|' read -r i d w pid <<<"$e"
		wd[i]=$w
		((pid > 0)) && pids+=("$i|$pid")
		# The oldest listed job of this runner (J_* is newest first): older
		# worker logs cannot belong to the list. Minutes only: the worker may
		# name its log a second before the listener's line.
		old=""
		for ((k = 0; k < ${#J_U[@]}; k++)); do
			[[ ${J_U[$k]} == "$i" && -n ${J_START[$k]} ]] && old=${J_START[$k]}
		done
		[[ -n $old ]] || continue
		old=${old//[-:]/}
		old=${old/ /-}
		old=${old:0:13}
		args+=("idx=$i")
		files=("$d"/_diag/Runner_*.log)
		if [[ -e ${files[0]} ]]; then
			k=$((${#files[@]} - 4))
			((k < 0)) && k=0
			args+=("${files[@]:$k}")
		fi
		for f in "$d"/_diag/Worker_*.log; do
			[[ -f $f ]] || continue
			stamp=${f##*/Worker_}
			[[ ${stamp:0:13} < $old ]] && continue
			args+=("$f")
		done
	done
	((${#pids[@]})) && rn_procs >"$RT_DIR/ps" 2>/dev/null &
	if ((${#args[@]})); then
		LC_ALL=C awk -v jf="$RT_DIR/j" "$RN_META_AWK" "$RT_DIR/j" "${args[@]}" 2>/dev/null >"$RT_DIR/m"
		[[ -s $RT_DIR/m ]] && cat "$RT_DIR/m"
		# Each repository's checkout folder, once per runner.
		while IFS='|' read -r tag k a b r _; do
			[[ $tag == M && -n $r && $r == */* ]] || continue
			i=${J_U[$k]}
			f="${wd[i]}/${r##*/}"
			case " ${seen[*]-} " in *" $i|${r##*/} "*) continue ;; esac
			seen+=("$i|${r##*/}")
			[[ -d $f && ! -L $f ]] && dus+=("$f")
		done <"$RT_DIR/m"
	fi
	((${#dus[@]})) && du -sk "${dus[@]}" >"$RT_DIR/du" 2>/dev/null &
	wait
	if [[ -r $RT_DIR/du ]]; then
		while IFS=$'\t' read -r k f; do
			for e in "${seen[@]}"; do
				i=${e%%|*}
				[[ $f == "${wd[i]}/${e#*|}" ]] && printf 'W|%s|%s|%s\n' "$i" "${e#*|}" "$k"
			done
		done <"$RT_DIR/du"
	fi
	if [[ -s $RT_DIR/ps ]]; then
		for e in "${pids[@]}"; do
			# The worker and everything below it: the job's own programs.
			LC_ALL=C awk -v root="${e#*|}" -v i="${e%%|*}" '
				{ sub(/\r$/, ""); pp[$1] = $2; cp[$1] = $3; rs[$1] = $4; n++; id[n] = $1 }
				END {
					in_[root] = 1
					do { more = 0; for (k = 1; k <= n; k++) { p = id[k]; if (!(p in in_) && (pp[p] in in_)) { in_[p] = 1; more = 1 } } } while (more)
					for (p in in_) if (p in rs) { m++; c += cp[p]; r += rs[p]; if (cp[p] == "-") nc = 1 }
					if (m) printf "L|%s|%d|%s|%d\n", i, m, (nc ? "" : sprintf("%.1f", c)), r
				}' "$RT_DIR/ps"
		done
	fi
	rm -rf "$RT_DIR"
	return 0
}

# --- GitHub API -------------------------------------------------------------
# gh when it is installed (it keeps its own login), else curl with GH_TOKEN /
# GITHUB_TOKEN. The token reaches curl in a config read from stdin: never in
# an argument list, never in a file.
GH_MODE=none # gh | token | none (set by the scan)

rn_api() { # METHOD HOST PATH [JSON] -> the answer on stdout; 0 on a 2xx status
	local m=$1 host=$2 path=$3 body=${4:-} tok=${GH_TOKEN:-${GITHUB_TOKEN:-}} base out code
	if command -v gh >/dev/null 2>&1; then
		local -a a=(api -X "$m" -H "Accept: application/vnd.github+json")
		[[ $host != github.com ]] && a+=(--hostname "$host")
		if [[ -n $body ]]; then
			printf '%s' "$body" | gh "${a[@]}" --input - "$path"
		else
			gh "${a[@]}" "$path" </dev/null
		fi
		return
	fi
	if [[ -z $tok ]]; then
		echo "no GitHub access: install gh and run 'gh auth login', or export GH_TOKEN" >&2
		return 3
	fi
	command -v curl >/dev/null 2>&1 || {
		echo "curl is not installed" >&2
		return 3
	}
	base=https://api.github.com
	[[ $host != github.com ]] && base="https://$host/api/v3"
	body=${body//\\/\\\\}
	body=${body//\"/\\\"}
	out=$({
		printf 'header = "Authorization: Bearer %s"\n' "$tok"
		printf 'header = "Accept: application/vnd.github+json"\n'
		printf 'request = "%s"\n' "$m"
		[[ -n $body ]] && printf 'header = "Content-Type: application/json"\ndata = "%s"\n' "$body"
	} | curl -sS -K - -w '\n%{http_code}' "$base/$path") || return 1
	code=${out##*$'\n'}
	out=${out%$'\n'*}
	printf '%s\n' "$out"
	[[ $code == 2* ]] && return 0
	rn_jget "$out" message && echo "$JV (HTTP $code)" >&2
	return 1
}

# The runners GitHub knows for each scope:
#   G|scope url|id|name|os|status|busy|labels (comma separated)
#   X|scope url|why it could not be read        Y|scope url|total
rn_gh_rows() { # scope-url flattened-answer : its Y and G lines
	LC_ALL=C awk -F'\t' -v sc="${1//|/!}" '
		{ gsub(/\|/, "!", $2) }
		$1 == "total_count" { print "Y|" sc "|" $2; next }
		{
			n = split($1, a, ".")
			if (a[1] != "runners") next
			k = a[2] + 0
			if (k > max) max = k
			seen[k] = 1
			if (n == 3) f[k, a[3]] = $2
			else if (n == 5 && a[3] == "labels" && a[5] == "name") lab[k] = lab[k] (lab[k] == "" ? "" : ",") $2
		}
		END {
			for (k = 0; k <= max; k++) if (seen[k])
				print "G|" sc "|" f[k, "id"] "|" f[k, "name"] "|" f[k, "os"] "|" f[k, "status"] "|" f[k, "busy"] "|" lab[k]
		}' "$2"
}

rn_remote_one() { # index : SC_*'s runners, 100 a page -> RT_DIR/o<index>.f, .2.f …
	local n t
	hq_get "o$1" "$SC_HOST" "$SC_API/actions/runners?per_page=100" || return
	while IFS=$'\t' read -r n t; do [[ $n == total_count ]] && break; done <"$RT_DIR/o$1.f"
	[[ $n == total_count && $t =~ ^[0-9]{1,6}$ ]] || return
	for ((n = 2; n <= 10 && (n - 1) * 100 < t; n++)); do
		hq_get "o$1.$n" "$SC_HOST" "$SC_API/actions/runners?per_page=100&page=$n" || return
	done
}

rn_remote() { # scope-url...
	local u i=0 n
	rn_tmp
	prog_total "$#"
	for u in "$@"; do
		rn_scope "$u" && rn_remote_one "$i" &
		i=$((i + 1))
	done
	wait
	i=0
	for u in "$@"; do
		if [[ -s $RT_DIR/o$i.f ]] && grep -q '^total_count' "$RT_DIR/o$i.f"; then
			rn_gh_rows "$u" "$RT_DIR/o$i.f"
			for ((n = 2; n <= 10; n++)); do
				[[ ! -s $RT_DIR/o$i.$n.f ]] || rn_gh_rows "$u" "$RT_DIR/o$i.$n.f" | LC_ALL=C grep '^G'
			done
		else
			local why=""
			[[ -r $RT_DIR/o$i.e ]] && IFS= read -r why <"$RT_DIR/o$i.e"
			why=${why//|/!}
			printf 'X|%s|%s\n' "${u//|/!}" "${why:-no answer}"
		fi
		prog_step
		i=$((i + 1))
	done
	rm -rf "$RT_DIR"
}

# GitHub's own record of one job (O on the JOBS sheet), from the run
# attempt's job list (first 100 jobs), matched by name and runner name:
#   H|status|conclusion|created|started|completed|html url|labels (comma separated)
#   S|step|status|conclusion|started|completed      (times "YYYY-MM-DD HH:MM:SS", UTC)
#   E|why it could not be read
rn_ghjob() { # host api-path job-name runner-name
	local why=""
	rn_tmp
	if rn_api GET "$1" "$2" >"$RT_DIR/o" 2>"$RT_DIR/e" && LC_ALL=C awk "$UT_FLAT_AWK" "$RT_DIR/o" >"$RT_DIR/f" 2>/dev/null &&
		grep -q '^total_count' "$RT_DIR/f"; then
		LC_ALL=C awk -F'\t' -v nm="$3" -v rn="$4" '
			function v(s) { gsub(/\|/, "!", s); if (s == "null") s = ""; return s }
			function tm(s) { s = v(s); sub(/T/, " ", s); sub(/Z$/, "", s); return s }
			{
				n = split($1, a, ".")
				if (a[1] != "jobs") next
				k = a[2] + 0
				if (k + 1 > nj) nj = k + 1
				if (n == 3) f[k, a[3]] = $2
				else if (n == 4 && a[3] == "labels") lab[k] = lab[k] (lab[k] == "" ? "" : ",") v($2)
				else if (n == 5 && a[3] == "steps") { s[k, a[4] + 0, a[5]] = $2; if (a[4] + 1 > ns[k]) ns[k] = a[4] + 1 }
			}
			END {
				b = -1
				for (k = 0; k < nj; k++) if (f[k, "name"] == nm) {
					if (f[k, "runner_name"] == rn) { b = k; break }
					if (b < 0) b = k
				}
				if (b < 0) { print "E|no job of that name in the run (GitHub lists the first 100)"; exit }
				print "H|" v(f[b, "status"]) "|" v(f[b, "conclusion"]) "|" tm(f[b, "created_at"]) "|" tm(f[b, "started_at"]) "|" \
					tm(f[b, "completed_at"]) "|" v(f[b, "html_url"]) "|" lab[b]
				for (i = 0; i < ns[b]; i++)
					print "S|" v(s[b, i, "name"]) "|" v(s[b, i, "status"]) "|" v(s[b, i, "conclusion"]) "|" \
						tm(s[b, i, "started_at"]) "|" tm(s[b, i, "completed_at"])
			}' "$RT_DIR/f"
	else
		[[ -r $RT_DIR/e ]] && IFS= read -r why <"$RT_DIR/e"
		why=${why//|/!}
		printf 'E|%s\n' "${why:-no answer}"
	fi
	rm -rf "$RT_DIR"
	return 0
}

rn_token() { # registration|remove scope-url -> TOK; 1 (and TOK_ERR) when the API gave none
	local out err
	TOK="" TOK_ERR=""
	rn_scope "$2" || {
		TOK_ERR="not a repository or organization: $2"
		return 1
	}
	rn_tmp
	out=$(rn_api POST "$SC_HOST" "$SC_API/actions/runners/$1-token" 2>"$RT_DIR/e")
	IFS= read -r err <"$RT_DIR/e"
	rm -rf "$RT_DIR"
	if rn_jget "$out" token && [[ -n $JV ]]; then
		TOK=$JV
		return 0
	fi
	TOK_ERR=${err:-no token in the answer}
	return 1
}

# The newest runner release: its version and this platform's SHA-256 (the
# release notes carry one per package between "BEGIN SHA <platform>" marks).
rn_latest() { # platform -> prints V|version|sha256; 1 when it cannot be read
	local out re
	command -v curl >/dev/null 2>&1 || return 1
	out=$(curl -fsSL -H "Accept: application/vnd.github+json" \
		https://api.github.com/repos/actions/runner/releases/latest 2>/dev/null) || return 1
	re='"tag_name"[[:space:]]*:[[:space:]]*"v([0-9]+\.[0-9]+\.[0-9]+)"'
	[[ $out =~ $re ]] || return 1
	local ver=${BASH_REMATCH[1]} sha=""
	re="BEGIN SHA $1 -->([0-9a-f]{64})"
	[[ $out =~ $re ]] && sha=${BASH_REMATCH[1]}
	printf 'V|%s|%s\n' "$ver" "$sha"
}

rn_sha256() { # file -> SHA ("" when no tool can compute it)
	SHA=""
	if command -v sha256sum >/dev/null 2>&1; then
		SHA=$(sha256sum "$1" 2>/dev/null)
	elif command -v shasum >/dev/null 2>&1; then
		SHA=$(shasum -a 256 "$1" 2>/dev/null)
	fi
	SHA=${SHA%%[[:space:]]*}
	SHA=${SHA#\\}
}

# --- State (filled by scan_apply) -------------------------------------------
PLAT="" # linux-x64, osx-arm64, win-x64 …
U_DIR=() U_STATE=() U_NAME=() U_URL=() U_POOL=() U_WORK=() U_ID=() U_EPH=() U_SVC=()
U_SVST=() U_PID=() U_BUSY=() U_VER=() U_SRC=() U_WP=() U_KB=() U_WKB=() U_SHORT=()
U_VPCT=() U_VFREE=()                # the volume of the work folder: % used, KB free
WE_U=() WE_KB=() WE_KIND=() WE_NAME=() # what the work folders hold
J_U=() J_START=() J_END=() J_RES=() J_NAME=()
G_SCOPE=() G_ID=() G_NAME=() G_OS=() G_ST=() G_BUSY=() G_LABELS=() G_KIND=()
SCAN_OK=0
# What the worker logs add (rn_meta, meta_apply). J_* below are sparse, by
# job index: the job message's time, job id, repository, workflow, run id /
# number / attempt, ref, sha, event, actor, server, PR head / base ref, the
# worker's exit code and the job's steps (P_*, from J_P0, J_PN of them).
# W_* is each repository's checkout folder size, U_L* the running job's
# process tree (count, cpu %, memory KB), by runner index.
META_KNOWN=0

meta_reset() {
	J_MT=() J_JID=() J_REPO=() J_WF=() J_RUN=() J_RNO=() J_ATT=() J_REF=() J_SHA=()
	J_EV=() J_ACTOR=() J_SRV=() J_HREF=() J_BREF=() J_CODE=() J_P0=() J_PN=()
	P_NAME=() P_START=() P_END=() P_RES=()
	W_U=() W_REPO=() W_KB=()
	U_LN=() U_LCPU=() U_LRSS=()
	META_KNOWN=0
}

gh_reset() {
	# GitHub's record (O): state "" / pending / ok / err, and for ok the
	# conclusion, created → started wait, link, labels and its steps (GS_*).
	J_GH=() J_GERR=() J_GCONC=() J_GWAIT=() J_GURL=() J_GLAB=() J_GS0=() J_GSN=()
	GS_NAME=() GS_RES=() GS_START=() GS_END=()
}

gh_code() { # a GitHub conclusion or status -> JC (the job_code colors)
	case $1 in
	success) JC=g ;;
	failure | timed_out | startup_failure) JC=r ;;
	cancelled | in_progress | queued | waiting | pending | action_required) JC=y ;;
	*) JC=d ;;
	esac
}

ghjob_apply() { # job index, the job's exit status : read rn_ghjob's answer
	local k=$1 tag a b c d e f g
	J_GH[k]=err J_GERR[k]="could not ask GitHub"
	if (($2 == 0)); then
		while IFS='|' read -r tag a b c d e f g; do
			case $tag in
			E) J_GERR[k]=$a ;;
			H)
				J_GH[k]=ok J_GCONC[k]=${b:-$a} J_GURL[k]=$f J_GLAB[k]=$g J_GWAIT[k]=""
				secs_between "$c" "$d" && J_GWAIT[k]=$JD
				J_GS0[k]=${#GS_NAME[@]} J_GSN[k]=0
				;;
			S)
				[[ ${J_GH[k]} == ok ]] || continue
				J_GSN[k]=$((J_GSN[k] + 1))
				GS_NAME+=("$a")
				GS_RES+=("${c:-$b}")
				GS_START+=("$d")
				GS_END+=("$e")
				;;
			esac
		done <"$BG_OUT"
	fi
	if [[ ${J_GH[k]} == ok ]]; then toast "GitHub's record of ${J_NAME[$k]}" "$GR"; else toast "${J_GERR[k]}" "$RE"; fi
}
meta_reset
gh_reset

meta_apply() { # stdin: rn_meta output
	local tag a b c d e f g h i j k l m n o p q x
	local -a xu=() xi=() xc=()
	meta_reset
	while IFS='|' read -r tag a b c d e f g h i j k l m n o p q; do
		[[ $a =~ ^[0-9]+$ ]] || continue
		case $tag in
		M)
			J_MT[a]=$b J_JID[a]=$c J_REPO[a]=$d J_WF[a]=$e J_RUN[a]=$f J_RNO[a]=$g J_ATT[a]=$h
			J_REF[a]=$i J_SHA[a]=$j J_EV[a]=$k J_ACTOR[a]=$l J_SRV[a]=$m J_HREF[a]=$n J_BREF[a]=$o
			;;
		P)
			[[ -n ${J_PN[a]-} ]] || J_P0[a]=${#P_NAME[@]} J_PN[a]=0
			J_PN[a]=$((J_PN[a] + 1))
			P_NAME+=("$b")
			P_START+=("$c")
			P_END+=("$d")
			P_RES+=("$e")
			;;
		X) xu+=("$a") xi+=("$b") xc+=("$c") ;;
		W) W_U+=("$a") W_REPO+=("$b") W_KB+=("$c") ;;
		L) U_LN[a]=$b U_LCPU[a]=$c U_LRSS[a]=$d ;;
		esac
	done
	for ((x = 0; x < ${#xi[@]}; x++)); do
		for ((a = 0; a < ${#J_U[@]}; a++)); do
			[[ ${J_U[$a]} == "${xu[$x]}" && ${J_JID[a]-} == "${xi[$x]}" ]] && J_CODE[a]=${xc[$x]}
		done
	done
	META_KNOWN=1
	return 0
}

meta_args() { # -> MA, rn_meta's arguments for every runner with a folder
	local i
	MA=()
	for ((i = 0; i < ${#U_DIR[@]}; i++)); do
		[[ ${U_STATE[$i]} == broken ]] && continue
		work_dir "$i"
		MA+=("$i|${U_DIR[$i]}|$WD|${U_BUSY[$i]:-0}")
	done
}

scan_apply() { # stdin: rn_scan output
	local tag a b c d e f g h i j k l m n o p got=0
	U_DIR=() U_STATE=() U_NAME=() U_URL=() U_POOL=() U_WORK=() U_ID=() U_EPH=() U_SVC=()
	U_SVST=() U_PID=() U_BUSY=() U_VER=() U_SRC=() U_WP=() U_SHORT=()
	J_U=() J_START=() J_END=() J_RES=() J_NAME=()
	meta_reset
	gh_reset
	gl_reset
	local -a okb=("${U_KB[@]}") owkb=("${U_WKB[@]}")
	U_KB=() U_WKB=() U_VPCT=() U_VFREE=()
	WE_U=() WE_KB=() WE_KIND=() WE_NAME=()
	while IFS="|" read -r tag a b c d e f g h i j k l m n o p; do
		case $tag in
		B)
			PLAT=$b GH_MODE=$d
			got=1
			;;
		U)
			U_DIR+=("$b")
			U_STATE+=("$c")
			[[ -n $d ]] || d=${b##*/}
			U_NAME+=("$d")
			U_URL+=("$e")
			U_POOL+=("$f")
			U_WORK+=("$g")
			U_ID+=("$h")
			U_EPH+=("${i:-0}")
			U_SVC+=("$j")
			U_SVST+=("$k")
			U_PID+=("$l")
			U_BUSY+=("${m:-0}")
			U_VER+=("$n")
			U_SRC+=("$o")
			U_WP+=("$p")
			if [[ -n $e ]] && rn_scope "$e"; then U_SHORT+=("$SC_SHORT"); else U_SHORT+=(""); fi
			# Sizes survive a rescan until the size job answers again.
			U_KB+=("${okb[$a]:-}")
			U_WKB+=("${owkb[$a]:-}")
			;;
		J)
			J_U+=("$a")
			J_START+=("$b")
			J_END+=("$c")
			J_RES+=("$d")
			J_NAME+=("$e")
			;;
		A | C | L) gl_line "$tag" "$a" "$b" "$c" "$d" "$e" "$f" "$g" "$h" ;;
		esac
	done
	((got)) || return 1
	SHEETS=$((5 + GL_ON))
	((SHEET < SHEETS)) || SHEET=0
	SCAN_OK=1
	return 0
}

work_dir() { # runner index -> WD, its work folder (absolute)
	local w=${U_WORK[$1]:-_work}
	case $w in
	/* | [A-Za-z]:*) WD=$w ;;
	*) WD=${U_DIR[$1]}/$w ;;
	esac
}

state_word() { # runner index -> SW (list word) / SWC (dot code)
	case ${U_STATE[$1]} in
	running)
		SW=running SWC=g
		((${U_BUSY[$1]:-0})) && SW=busy SWC=y
		;;
	new) SW="not set up" SWC=y ;;
	broken) SW=broken SWC=r ;;
	*)
		SW=stopped SWC=d
		[[ ${U_SVST[$1]} == failed ]] && SW=failed SWC=r
		;;
	esac
}

# --- Non-interactive tables (work without lib/tui.sh) -----------------------
tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'runners: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin runners "$@" || return "$CK_RC"
	scan_apply <<EOF
$(rn_scan)
EOF
	for ((i = 0; i < ${#U_DIR[@]}; i++)); do
		n=${U_NAME[$i]:-${U_DIR[$i]}}
		state_word "$i"
		case $SW in
		running | busy) ck_add ok "$n" "$SW" ;;
		"not set up") ck_add ok "$n" "$SW" ;;
		failed | broken) ck_add crit "$n" "$SW" ;;
		*)
			# Without a service it only runs while somebody has it open.
			if [[ -n ${U_SVC[$i]} ]] || ((${#CK_ONLY[@]})); then
				ck_add crit "$n" "$SW: it takes no jobs"
			else
				ck_add ok "$n" "$SW, no service"
			fi
			;;
		esac
	done
	if ((GL_ON)); then
		if [[ $GL_RUN == down ]]; then
			ck_add crit gitlab-runner "its service is enabled and does not run"
		else ck_add ok gitlab-runner "$GL_RUN"; fi
	fi
	if [[ -e $GD_CONF ]]; then
		n=$(gd_job)
		gd_apply "${n#K|}"
		if [[ $GD_ST != ok ]]; then
			ck_add warn "disk guard" "its file changed or cannot be read: it removes nothing until it is confirmed again"
		elif [[ $GD_SC != on ]]; then
			ck_add warn "disk guard" "its schedule is gone"
		elif gd_late; then
			ck_add warn "disk guard" "no run for longer than its schedule says"
		elif [[ ${GD_CODE:-0} != 0 ]]; then
			ck_add warn "disk guard" "$GD_TEXT"
		else
			ck_add ok "disk guard" "${GD_TEXT:-no run yet}"
		fi
	fi
	ck_end
}

cli_verb() { # clean|upgrade RUNNER (act_cli, lib/tui.sh)
	local i k=-1
	scan_apply <<<"$(rn_scan)"
	LOADED=1
	for ((i = 0; i < ${#U_DIR[@]}; i++)); do
		[[ ${U_NAME[$i]} == "$2" || ${U_DIR[$i]} == "$2" ]] || continue
		if ((k >= 0)); then
			cli_bad "two runners are called \"$2\": give the folder"
			return 1
		fi
		k=$i
	done
	build_list
	if ((k < 0)) || ! cli_sel "$k"; then
		cli_bad "no runner here is called \"$2\""
		return 1
	fi
	if [[ $1 == upgrade ]]; then do_upgrade; else do_clean; fi
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i d w
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'runners: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(rn_scan)
EOF
	meta_args
	((${#MA[@]})) && ((${#J_U[@]})) && meta_apply <<EOF
$(rn_meta "${MA[@]}")
EOF
	js_open runners
	js_val platform "$PLAT" home "$RUNNERS_HOME"
	js_table runners
	for ((i = 0; i < ${#U_DIR[@]}; i++)); do
		state_word "$i"
		w=""
		[[ -n ${U_SVC[$i]} ]] && w=${U_SVST[$i]:-unknown}
		js_row name "${U_NAME[$i]}" state "$SW" service "$w" runner_version "${U_VER[$i]}" scope "${U_SHORT[$i]}" folder "${U_DIR[$i]}"
	done
	if ((GL_ON)); then
		js_table gitlab
		for ((i = 0; i < ${#GL_NAME[@]}; i++)); do
			gl_state "$i"
			js_row name "${GL_NAME[$i]}" state "$SW" executor "${GL_EXE[$i]}" server "${GL_URL[$i]}" id "${GL_ID[$i]}" image "${GL_IMG[$i]}"
		done
	fi
	js_table jobs
	for ((i = 0; i < ${#J_NAME[@]}; i++)); do
		d=""
		job_dur "$i" && d=$JD
		js_row name "${J_NAME[$i]}" repository "${J_REPO[i]:-}" result "${J_RES[$i]}" started "${J_START[$i]}" ended "${J_END[$i]}" \
			seconds# "$d" runner "${U_NAME[${J_U[$i]}]:-}"
	done
	js_close
}

print_plain() {
	local i n w r d shown=0
	scan_apply <<EOF
$(rn_scan)
EOF
	meta_args
	((${#MA[@]})) && ((${#J_U[@]})) && meta_apply <<EOF
$(rn_meta "${MA[@]}")
EOF
	printf '\n  %s %s\n' "RUNNERS" "$TOOLBOX_VERSION"
	printf '  GitHub Actions self-hosted runners on this machine · platform %s · GitHub access: %s\n' \
		"${PLAT:-?}" "$GH_MODE"
	printf '\n  RUNNERS (%s)\n' "${#U_DIR[@]}"
	if ((${#U_DIR[@]} == 0)); then
		printf '  none found in %s (or %s)\n' "$RUNNERS_HOME" "${CONF_FILE##*/}"
	else
		printf '  %-24s %-11s %-9s %-9s %-28s %s\n' NAME STATE SERVICE VERSION SCOPE FOLDER
		for ((i = 0; i < ${#U_DIR[@]}; i++)); do
			state_word "$i"
			n=${U_NAME[$i]//[[:cntrl:]]/?}
			((${#n} > 24)) && n="${n:0:23}~"
			w="-"
			[[ -n ${U_SVC[$i]} ]] && w=${U_SVST[$i]:-unknown}
			printf '  %-24s %-11s %-9s %-9s %-28s %s\n' "$n" "$SW" "$w" "${U_VER[$i]:--}" \
				"${U_SHORT[$i]:--}" "${U_DIR[$i]}"
		done
	fi
	if ((GL_ON)); then
		printf '\n  GITLAB RUNNERS (%s)\n' "${#GL_NAME[@]}"
		((GL_OK)) || printf '  %s can only be read by root\n' "$GL_CFG"
		((${#GL_NAME[@]})) && printf '  %-24s %-11s %-10s %s\n' NAME STATE EXECUTOR SERVER
		for ((i = 0; i < ${#GL_NAME[@]}; i++)); do
			gl_state "$i"
			n=${GL_NAME[$i]}
			((${#n} > 24)) && n="${n:0:23}~"
			printf '  %-24s %-11s %-10s %s\n' "$n" "$SW" "${GL_EXE[$i]}" "${GL_URL[$i]}"
		done
	fi
	printf '\n  RECENT JOBS (%s, from the runners'"'"' own logs)\n' "${#J_NAME[@]}"
	if ((${#J_NAME[@]})); then
		printf '  %-20s %-10s %-8s %-20s %-24s %s\n' "WHEN (UTC)" RESULT TOOK RUNNER REPO JOB
		for ((i = 0; i < ${#J_NAME[@]} && shown < 20; i++)); do
			w=${J_END[$i]:-${J_START[$i]}}
			n=${U_NAME[${J_U[$i]}]:-?}
			n=${n//[[:cntrl:]]/?}
			((${#n} > 20)) && n="${n:0:19}~"
			r=${J_REPO[i]:--}
			((${#r} > 24)) && r="${r:0:23}~"
			d="-"
			if job_dur "$i"; then
				dur_txt "$JD"
				d=$DUR
			fi
			printf '  %-20s %-10s %-8s %-20s %-24s %s\n' "$w" "${J_RES[$i]}" "$d" "$n" "$r" "${J_NAME[$i]}"
			shown=$((shown + 1))
		done
	fi
	printf '\n  %s\n\n' "Run ./cli.sh runners in a terminal to create and manage runners."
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
	[[ -z ${_TUI_LIB_LOADED:-} ]] || cli_help
}

# ============================================================================
#  The TUI (needs lib/tui.sh)
# ============================================================================
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_is_admin() { MSYS_NO_PATHCONV=1 net session >/dev/null 2>&1; }

SHEETS=5 # 0 runners  1 github  2 jobs  3 setup  4 queue  5 gitlab (only with gitlab-runner, scan_apply)
SHEET=0
SEL_MEM=(0 0 0 0 0 0)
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
TUI_NAME="Runners"
SUBTITLE="github actions self-hosted runners"
SHEET_FULL=(RUNNERS GITHUB JOBS SETUP QUEUE GITLAB)
SHEET_ABBR=(RUN HUB JOBS SET QUE GL)
SHEET_COUNTED=(1 1 1 0 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="start"
MARKS=" " # registrations on the GITHUB sheet
MARK_ACT="E labels of all"
NMARK=0
F_MK=()
F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

LOADED=0
JOB="" # scan | sizes | remote | latest | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0 0 0)
REMOTE=idle # idle (never asked) | pending | loaded
WANT_REMOTE=0
WANT_SIZES=0
WANT_META=0
SIZES_KNOWN=0
SCOPES=() # every scope url: the local runners' and the watched ones
T_URLS=() # targets.conf
LATEST_VER="" LATEST_SHA=""
CACHE_KB=""
V_ROWS=("GitHub access" "Latest runner" "Runners folder" "Download cache" "Watched scopes" "Disk guard")
RN_TOK=""   # a registration / removal token, only while its command runs
RN_ROOTOK=0 # the user agreed to run the runner as root
RN_AS=""    # root on Linux: the account the new runner belongs to ("" = us)
RN_MK=0     # that account has to be created
RN_DOCK=0   # … and joins the docker group
RN_NAME_RE='^[A-Za-z_][A-Za-z0-9_.-]{0,31}$'

# --- Scopes -----------------------------------------------------------------
targets_load() {
	local line
	T_URLS=()
	[[ -r $TARGETS_FILE ]] || return 0
	while IFS= read -r line || [[ -n $line ]]; do
		line=${line%$'\r'}
		line=${line%%[[:space:]]*}
		[[ -z $line || $line == \#* ]] && continue
		rn_scope "$line" && T_URLS+=("$SC_URL")
	done <"$TARGETS_FILE"
	return 0
}

scopes_build() {
	local u s
	SCOPES=()
	for u in "${U_URL[@]}" "${T_URLS[@]}"; do
		[[ -n $u ]] || continue
		for s in "${SCOPES[@]}"; do [[ $s == "$u" ]] && continue 2; done
		SCOPES+=("$u")
	done
	return 0
}

remote_apply() { # stdin: rn_remote output
	local tag a b c d e f g
	G_SCOPE=() G_ID=() G_NAME=() G_OS=() G_ST=() G_BUSY=() G_LABELS=() G_KIND=()
	while IFS="|" read -r tag a b c d e f g; do
		case $tag in
		G)
			G_KIND+=(runner)
			G_SCOPE+=("$a")
			G_ID+=("$b")
			G_NAME+=("$c")
			G_OS+=("$d")
			G_ST+=("$e")
			G_BUSY+=("$f")
			G_LABELS+=("$g")
			;;
		X | Y)
			[[ $tag == Y && $b != 0 ]] && continue
			if [[ $tag == X ]]; then G_KIND+=(err); else G_KIND+=(empty); fi
			G_SCOPE+=("$a")
			G_ID+=("")
			G_NAME+=("$b")
			G_OS+=("")
			G_ST+=("")
			G_BUSY+=("")
			G_LABELS+=("")
			;;
		esac
	done
	return 0
}

remote_of() { # runner index -> RG, its row on GitHub; 1 when unknown
	local k
	for ((k = 0; k < ${#G_ID[@]}; k++)); do
		[[ ${G_KIND[$k]} == runner && ${G_SCOPE[$k]} == "${U_URL[$1]}" ]] || continue
		if [[ -n ${U_ID[$1]} && ${G_ID[$k]} == "${U_ID[$1]}" ]]; then
			RG=$k
			return 0
		fi
	done
	return 1
}

local_of() { # github row -> LG, the runner folder here; 1 when it is elsewhere
	local k
	[[ ${G_KIND[$1]} == runner ]] || return 1
	for ((k = 0; k < ${#U_DIR[@]}; k++)); do
		if [[ ${U_URL[$k]} == "${G_SCOPE[$1]}" && -n ${U_ID[$k]} && ${U_ID[$k]} == "${G_ID[$1]}" ]]; then
			LG=$k
			return 0
		fi
	done
	return 1
}

# --- Job control ------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="looking for runners…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	prog_begin
	bg_start rn_scan && return 0
	JOB=""
	scan_apply <<EOF
$(rn_scan)
EOF
	LOADED=1
	scopes_build
	build_list
}

next_job() { # the follow-up jobs, one at a time: GitHub, the jobs' worker logs, sizes
	local i
	bg_busy && return 0
	if ((WANT_REMOTE)); then
		WANT_REMOTE=0
		scopes_build
		if ((${#SCOPES[@]} == 0)); then
			REMOTE=loaded
			G_KIND=()
			build_list
		else
			REMOTE=pending
			JOB=remote
			BUSY_MSG="asking GitHub…"
			prog_begin
			bg_start rn_remote "${SCOPES[@]}" || JOB=""
			return 0
		fi
	fi
	if ((WANT_QUEUE)); then
		WANT_QUEUE=0
		QUEUE=pending
		JOB=queue
		BUSY_MSG="asking GitHub for waiting jobs…"
		prog_begin
		bg_start rn_queue && return 0
		JOB=""
	fi
	if ((WANT_META)); then
		WANT_META=0
		meta_args
		JOB=meta
		BUSY_MSG="reading the jobs' logs…"
		prog_begin
		bg_start rn_meta ${MA[@]+"${MA[@]}"} && return 0
		JOB=""
	fi
	if ((WANT_SIZES)); then
		WANT_SIZES=0
		local -a a=()
		for ((i = 0; i < ${#U_DIR[@]}; i++)); do
			[[ ${U_STATE[$i]} == broken ]] && continue
			work_dir "$i"
			a+=("$i|${U_DIR[$i]}|$WD")
		done
		JOB=sizes
		BUSY_MSG="measuring folders…"
		prog_begin
		bg_start rn_sizes "${a[@]}" || JOB=""
	fi
	return 0
}

want_remote() { # the GITHUB sheet needs its list (first visit, r, after a change)
	WANT_REMOTE=1
	want_drop
}

want_drop() { # a local job gives way to what the user asked for, and runs again later
	case $JOB in
	sizes | meta)
		bg_stop
		[[ $JOB == sizes ]] && WANT_SIZES=1
		[[ $JOB == meta ]] && WANT_META=1
		JOB=""
		;;
	esac
	next_job
}

job_collect() { # apply a finished job's result; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j tag a b c d
	bg_poll || rc=$?
	((rc == 1)) && return 1
	j=$JOB
	JOB=""
	prog_end
	case $j in
	scan)
		LOADED=1
		if ((rc == 0)) && scan_apply <"$BG_OUT"; then
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			toast "could not read the runner folders — press r to retry" "$RE"
		fi
		scopes_build
		build_list
		WANT_SIZES=1
		WANT_META=1
		;;
	meta)
		if ((rc == 0)); then meta_apply <"$BG_OUT"; else META_KNOWN=1; fi
		build_list
		;;
	ghjob)
		[[ -n $GHJ_K ]] && ghjob_apply "$GHJ_K" "$rc"
		GHJ_K=""
		;;
	sizes)
		if ((rc == 0)); then
			WE_U=() WE_KB=() WE_KIND=() WE_NAME=()
			while IFS='|' read -r tag a b c d; do
				case $tag in
				Z)
					U_KB[a]=$b
					U_WKB[a]=${c%%|*}
					IFS='|' read -r U_VPCT[a] U_VFREE[a] <<<"$d"
					;;
				T)
					WE_U+=("$a")
					WE_KB+=("$b")
					WE_KIND+=("$c")
					WE_NAME+=("$d")
					;;
				C) CACHE_KB=$a ;;
				K) gd_apply "$a|$b|$c|$d" ;;
				esac
			done <"$BG_OUT"
			SIZES_KNOWN=1
			build_list
		fi
		;;
	remote)
		REMOTE=loaded
		if ((rc == 0)); then remote_apply <"$BG_OUT"; else toast "could not ask GitHub — press r to retry" "$RE"; fi
		build_list
		;;
	queue)
		QUEUE=loaded
		if ((rc == 0)); then queue_apply <"$BG_OUT"; else toast "could not ask GitHub — press r to retry" "$RE"; fi
		build_list
		;;
	latest)
		if ((rc == 0)) && IFS='|' read -r tag a b <"$BG_OUT" && [[ $tag == V && -n $a ]]; then
			LATEST_VER=$a LATEST_SHA=$b
			toast "latest runner release: $a" "$GR"
		else
			toast "could not read the latest release (network?)" "$RE"
		fi
		build_list
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		[[ $REMOTE == loaded ]] && WANT_REMOTE=1
		start_scan
		return 0
		;;
	esac
	next_job
	return 0
}

on_return() {
	targets_load
	[[ $REMOTE == loaded ]] && WANT_REMOTE=1
	start_scan
}

# --- Lists ------------------------------------------------------------------
job_code() { # result -> JC
	case $1 in
	Succeeded) JC=g ;;
	Failed) JC=r ;;
	running | Canceled | Abandoned) JC=y ;;
	*) JC=d ;;
	esac
}

setup_row() { # row -> SR_ST / SR_C
	SR_ST="-" SR_C=d
	case $1 in
	0)
		case $GH_MODE in
		gh) SR_ST="gh" SR_C=g ;;
		token) SR_ST="token" SR_C=g ;;
		*) SR_ST="none" SR_C=y ;;
		esac
		;;
	1) [[ -n $LATEST_VER ]] && SR_ST=$LATEST_VER SR_C=g ;;
	2)
		SR_ST="${#U_DIR[@]}"
		((${#U_DIR[@]})) && SR_C=g
		;;
	3)
		if [[ -n $CACHE_KB ]]; then
			kb_human "$CACHE_KB"
			SR_ST=$KBH
			((CACHE_KB > 0)) && SR_C=g
		elif ((LOADED)) && ((! SIZES_KNOWN)); then
			SR_ST="…"
		fi
		;;
	4)
		SR_ST="${#T_URLS[@]}"
		((${#T_URLS[@]})) && SR_C=g
		;;
	5)
		if ((! GD_SEEN)); then
			((LOADED)) && SR_ST="…"
		elif [[ $GD_ST == off ]]; then
			SR_ST=off
		elif [[ $GD_ST == ok && $GD_SC == on ]]; then
			SR_ST="from $GD_PCT%" SR_C=g
			if [[ ${GD_CODE:-0} != 0 ]] || gd_late; then SR_C=y; fi
		else SR_ST=stopped SR_C=r; fi
		;;
	esac
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(RUNNER STATE SIZE SCOPE:26 VERSION:9 "LAST JOB:34" SERVICE:10 PID:7:r FOLDER:40) ;;
	1) COLH=(RUNNER STATE OS LABELS:40 HERE:4 ID:7:r) ;;
	2) COLH=(JOB RESULT TIME BRANCH:22 STARTED:16 WORKFLOW:20 BY:16 REPOSITORY:28) ;;
	3) COLH=(ITEM STATE "") ;;
	5) COLH=(RUNNER STATE EXECUTOR SERVER:32 IMAGE:28 ID:8:r) ;;
	4) COLH=(JOB STATE WAITS LABELS:34 WORKFLOW:20 BRANCH:20) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 a="" b=""
	case $SHEET in
	0)
		last_job "$i" && a="${J_RES[LJ]} · ${J_NAME[LJ]}"
		b=${U_SVST[i]:-unknown}
		[[ -n ${U_SVC[i]} ]] || b=none
		ROWC=("${U_SHORT[i]:-${U_URL[i]}}" "${U_VER[i]}" "$a" "$b" "${U_PID[i]}" "${U_DIR[i]}")
		;;
	1)
		[[ ${G_KIND[i]} == runner ]] || return 0
		local k
		for ((k = 0; k < ${#U_NAME[@]}; k++)); do
			[[ ${U_NAME[k]} == "${G_NAME[i]}" ]] && remote_of "$k" && ((RG == i)) && a=yes && break
		done
		ROWC=("${G_LABELS[i]//,/, }" "$a" "${G_ID[i]}")
		;;
	2) ROWC=("${J_HREF[i]:-${J_REF[i]-}}" "${J_START[i]:0:16}" "${J_WF[i]-}" "${J_ACTOR[i]-}" "${J_REPO[i]-}") ;;
	5) ROWC=("${GL_URL[i]}" "${GL_IMG[i]}" "${GL_ID[i]}") ;;
	4) ROWC=("${QJ_LAB[i]//,/, }" "${QJ_WF[i]}" "${QJ_REF[i]}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=() F_SUB=()
	NMARK=0
	NHEAD=0
	local i s code aux st nocase=0 nr=0
	for ((i = 0; i < ${#G_KIND[@]}; i++)); do [[ ${G_KIND[$i]} == runner ]] && nr=$((nr + 1)); done
	CNT=("${#U_DIR[@]}" "$nr" "${#J_NAME[@]}" "" "${#QJ_REPO[@]}" "${#GL_NAME[@]}")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	case $SHEET in
	0)
		for ((i = 0; i < ${#U_DIR[@]}; i++)); do
			state_word "$i"
			aux="-"
			if [[ -n ${U_KB[$i]} ]]; then
				kb_human "${U_KB[$i]}"
				aux=$KBH
			elif ((! SIZES_KNOWN)); then
				aux="…"
			fi
			add_row "$i" "${U_NAME[$i]}" "$SW" "$SWC" "$aux" \
				"${U_NAME[$i]} $SW ${U_SHORT[$i]} ${U_DIR[$i]} ${U_SVC[$i]}"
		done
		;;
	1)
		if [[ $REMOTE == loaded ]]; then
			for s in "${SCOPES[@]}"; do
				rn_scope "$s" || continue
				add_head "$SC_SHORT"
				for ((i = 0; i < ${#G_KIND[@]}; i++)); do
					[[ ${G_SCOPE[$i]} == "$s" ]] || continue
					case ${G_KIND[$i]} in
					err) add_row "$i" "cannot read: ${G_NAME[$i]}" "error" r "" "error ${G_NAME[$i]} $SC_SHORT" ;;
					empty) add_row "$i" "(no runners registered)" "-" d "" "none $SC_SHORT" ;;
					*)
						st=${G_ST[$i]} code=d
						[[ $st == online ]] && code=g
						[[ ${G_BUSY[$i]} == true ]] && st=busy code=y
						add_row "$i" "${G_NAME[$i]}" "$st" "$code" "${G_OS[$i]}" \
							"${G_NAME[$i]} $st ${G_OS[$i]} ${G_LABELS[$i]} $SC_SHORT"
						;;
					esac
				done
				add_head_end
			done
		fi
		;;
	2)
		for ((i = 0; i < ${#J_NAME[@]}; i++)); do
			job_code "${J_RES[$i]}"
			aux="-"
			if job_dur "$i"; then
				dur_txt "$JD"
				aux=$DUR
			fi
			s=${J_NAME[$i]}
			[[ -n ${J_REPO[i]-} ]] && s+=" · ${J_REPO[i]##*/}"
			add_row "$i" "$s" "${J_RES[$i]}" "$JC" "$aux" \
				"${J_NAME[$i]} ${J_RES[$i]} ${U_NAME[${J_U[$i]}]:-} ${J_START[$i]} ${J_END[$i]} ${J_REPO[i]-} ${J_WF[i]-} ${J_REF[i]-} ${J_HREF[i]-} ${J_EV[i]-} ${J_ACTOR[i]-} ${J_SHA[i]-} ${J_RUN[i]-}" \
				"${U_NAME[${J_U[$i]}]:--}"
		done
		;;
	3)
		for ((i = 0; i < ${#V_ROWS[@]}; i++)); do
			setup_row "$i"
			add_row "$i" "${V_ROWS[$i]}" "$SR_ST" "$SR_C" "" "${V_ROWS[$i]}"
		done
		;;
	4) queue_rows ;;
	5) gl_rows ;;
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

# --- Rendering (fork-free) --------------------------------------------------
prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=refresh
	if ! sel_gi; then
		case $SHEET in
		0) PRIM="new runner" ;;
		1) [[ $REMOTE == idle ]] && PRIM="ask GitHub" ;;
		4) PRIM="ask GitHub" ;;
		5) PRIM=register ;;
		esac
		return
	fi
	case $SHEET in
	0)
		case ${U_STATE[$GI]} in
		running) PRIM=stop ;;
		new) PRIM=register ;;
		broken) PRIM=view ;;
		*) PRIM=start ;;
		esac
		;;
	1)
		case ${G_KIND[$GI]} in
		runner) PRIM=view ;;
		empty) PRIM="new runner" ;;
		*) PRIM=retry ;;
		esac
		;;
	2) PRIM="job log" ;;
	4) PRIM="ask again" ;;
	5) PRIM=verify ;;
	3)
		case $GI in
		0) PRIM="test access" ;;
		1) PRIM="check now" ;;
		2) PRIM="adopt a folder" ;;
		3) PRIM="clear" ;;
		4) PRIM="edit the list" ;;
		5) if [[ $GD_ST == ok && $GD_SC == on ]]; then PRIM="see or switch off"; else PRIM="set up"; fi ;;
		esac
		;;
	esac
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	if ((! LOADED)); then
		det_head "runners"
		DL+=("${TX}Looking for runner folders…${R}")
		return
	fi
	case $SHEET in
	0)
		det_head "no runners yet"
		dl_wrap "$TX" "A self-hosted runner is a folder with GitHub's runner program, registered to a repository or an organization. It picks up the jobs whose runs-on asks for it."
		DL+=("")
		dl_wrap "$DI" "New runners go to ${RUNNERS_HOME}."
		DL+=("")
		dl_keys "i|new runner" "I|adopt a folder you have"
		;;
	1)
		det_head "github"
		if [[ $REMOTE == pending ]]; then
			DL+=("${TX}Asking GitHub…${R}")
		elif [[ $REMOTE == idle ]]; then
			dl_wrap "$TX" "The runners GitHub has registered for your repositories and organizations. Nothing was asked yet."
			DL+=("")
			dl_keys "Enter|ask GitHub"
		else
			dl_wrap "$TX" "No repository or organization to ask about yet: create a runner, or add a scope on the SETUP sheet (Watched scopes)."
		fi
		;;
	2)
		det_head "no jobs"
		dl_wrap "$TX" "Jobs appear here once a runner on this machine has run one (read from its _diag logs)."
		;;
	4)
		det_head "queue"
		if [[ $QUEUE == pending || $JOB == remote ]]; then
			DL+=("${TX}Asking GitHub…${R}")
		elif [[ $QUEUE == idle ]]; then
			dl_wrap "$TX" "Jobs that wait for a self-hosted runner, and whether one of yours can take them. Nothing was asked yet."
		else
			dl_wrap "$TX" "No job waits for a self-hosted runner."
			queue_note
		fi
		DL+=("")
		dl_keys "Enter|ask GitHub"
		;;
	5) det_gl_empty ;;
	esac
}

last_job() { # runner index -> LJ (index into J_*) ; 1 when none
	local k
	for ((k = 0; k < ${#J_U[@]}; k++)); do
		[[ ${J_U[$k]} == "$1" ]] && LJ=$k && return 0
	done
	return 1
}

job_dur() { # job index -> JD (seconds from start to end; "" while open or unreadable)
	secs_between "${J_START[$1]}" "${J_END[$1]}"
}

secs_between() { # "YYYY-MM-DD HH:MM:SS" twice -> JD (seconds from the first to the second)
	# The logs' UTC stamps; a span past midnight adds a day (a span longer
	# than a day is not told apart, the runner's job limit is 6 h).
	local a=$1 b=$2 x y
	JD=""
	[[ ${#a} -ge 19 && ${#b} -ge 19 ]] || return 1
	[[ ${a:11:8} =~ ^[0-9]{2}:[0-9]{2}:[0-9]{2}$ && ${b:11:8} =~ ^[0-9]{2}:[0-9]{2}:[0-9]{2}$ ]] || return 1
	x=$((10#${a:11:2} * 3600 + 10#${a:14:2} * 60 + 10#${a:17:2}))
	y=$((10#${b:11:2} * 3600 + 10#${b:14:2} * 60 + 10#${b:17:2}))
	[[ ${a:0:10} != "${b:0:10}" ]] && y=$((y + 86400))
	((y >= x)) || return 1
	JD=$((y - x))
}

dur_txt() { # seconds -> DUR ("42s", "3m 48s", "1h 05m")
	local t=$1
	if ((t < 60)); then
		DUR="${t}s"
	elif ((t < 3600)); then
		DUR="$((t / 60))m $((t % 60))s"
	else
		printf -v DUR '%dh %02dm' $((t / 3600)) $((t % 3600 / 60))
	fi
}

rn_hist() { # runner index, job name ("" = every job) -> RH_CODES, RH_DUR, RH_N, RH_BAD, RH_OK, RH_ND
	# The runner's jobs oldest first (J_* is newest first): one strip code per
	# job (job_code) and the finished ones' durations for a sparkline.
	local k
	RH_CODES="" RH_DUR="" RH_N=0 RH_BAD=0 RH_OK=0 RH_ND=0
	for ((k = ${#J_U[@]} - 1; k >= 0; k--)); do
		[[ ${J_U[$k]} == "$1" ]] || continue
		[[ -z $2 || ${J_NAME[$k]} == "$2" ]] || continue
		job_code "${J_RES[$k]}"
		RH_CODES+=$JC
		RH_N=$((RH_N + 1))
		[[ ${J_RES[$k]} == Failed ]] && RH_BAD=$((RH_BAD + 1))
		[[ ${J_RES[$k]} == Succeeded ]] && RH_OK=$((RH_OK + 1))
		if job_dur "$k"; then
			RH_DUR+="${RH_DUR:+ }$JD"
			RH_ND=$((RH_ND + 1))
		fi
	done
}

det_rn_jobs() { # runner index, job name ("" = every job) : the result strip and the durations
	local lbl=results dl=duration
	rn_hist "$1" "$2"
	((RH_N)) || return 0
	[[ -n $2 ]] && lbl=runs
	det_strip "$lbl" "$RH_CODES" "$RH_N, $RH_BAD failed"
	if ((RH_ND > 1)); then
		dur_txt "${RH_DUR##* }"
		det_spark_row "$dl" RH_DUR "$DUR" 0
		local d sum=0 max=0 m
		for d in $RH_DUR; do
			sum=$((sum + d))
			((d > max)) && max=$d
		done
		dur_txt "$max"
		m=$DUR
		dur_txt $((sum / RH_ND))
		det_field average "$DUR · longest $m"
	fi
	# Of the runs that finished either way (not canceled, not open).
	((RH_OK + RH_BAD)) && det_field success "$((RH_OK * 100 / (RH_OK + RH_BAD)))% of $((RH_OK + RH_BAD))"
	return 0
}

det_rn_disk() { # runner index : program vs work folder, and every runner's size (this one in the accent)
	local i=$1 k n=0 c t w
	local -a it=()
	[[ ${U_KB[$i]} =~ ^[0-9]+$ ]] || return 0
	for ((k = 0; k < ${#U_DIR[@]}; k++)); do
		[[ ${U_KB[$k]:-} =~ ^[0-9]+$ ]] || continue
		c=c
		((k == i)) && c=a
		kb_human "${U_KB[$k]}"
		it+=("${U_NAME[$k]:-${U_DIR[$k]##*/}}|${U_KB[$k]}|$KBH|$c")
		n=$((n + 1))
	done
	w=${U_WKB[$i]:-}
	[[ $w =~ ^[0-9]+$ ]] && ((w <= U_KB[i] && U_KB[i] > 0)) || w=""
	[[ -n $w ]] || ((n > 1)) || return 1 # nothing to draw: the caller keeps its size row
	det_sub "disk"
	if [[ -n $w ]]; then
		kb_human $((U_KB[i] - w))
		t=$KBH
		kb_human "$w"
		det_stack space "runner|$((U_KB[i] - w))|c|$t" "work|$w|y|$KBH"
		det_rn_work "$i"
	fi
	((n > 1)) && det_bars 0 "${it[@]}"
	return 0
}

det_rn_work() { # runner index : the volume, and the work folder by kind
	local i=$1 k x c
	local -a kb=(0 0 0 0 0) it=() nm=("checkouts" "tool cache" "actions" "temporary" "other")
	if [[ -n ${U_VPCT[i]-} ]]; then
		c=g
		((U_VPCT[i] >= 85)) && c=y
		((U_VPCT[i] >= 95)) && c=r
		kb_human "${U_VFREE[i]}"
		det_meter_row volume "${U_VPCT[i]}" "${U_VPCT[i]}% · $KBH free" "$c"
	fi
	for ((k = 0; k < ${#WE_U[@]}; k++)); do
		[[ ${WE_U[$k]} == "$i" ]] || continue
		case ${WE_KIND[$k]} in checkout) x=0 ;; cache) x=1 ;; actions) x=2 ;; temp | left) x=3 ;; *) x=4 ;; esac
		kb[x]=$((kb[x] + WE_KB[k]))
	done
	for ((k = 0; k < 5; k++)); do
		((kb[k])) || continue
		kb_human "${kb[$k]}"
		it+=("${nm[$k]}|${kb[$k]}|$KBH|y")
	done
	((${#it[@]} > 1)) && det_bars 0 "${it[@]}"
	return 0
}

det_runner() {
	local i=$1 st=${U_STATE[$1]} extra=""
	det_head "${U_NAME[$i]}"
	state_word "$i"
	[[ -n ${U_PID[$i]} ]] && extra=" · pid ${U_PID[$i]}"
	det_state "$SWC" "$SW$extra"
	case $st in
	broken)
		det_field folder "${U_DIR[$i]}"
		dl_wrap "$RE" "The folder is gone or holds no runner (no ${CFG_SCRIPT})."
		cta_mark
		dl_keys "d|forget it" "r|refresh"
		return
		;;
	new)
		det_field folder "${U_DIR[$i]}"
		det_field version "${U_VER[$i]:--}"
		dl_wrap "$TX" "Unpacked but not registered with GitHub yet."
		cta_mark
		dl_cta "$SWC" "$SW" "register"
		dl_keys "d|remove" "v|view"
		return
		;;
	esac
	det_field scope "${U_SHORT[$i]:-${U_URL[$i]:--}}"
	[[ -n ${U_POOL[$i]} ]] && det_field group "${U_POOL[$i]}"
	if remote_of "$i"; then
		extra=${G_ST[$RG]}
		[[ ${G_BUSY[$RG]} == true ]] && extra="busy"
		det_field github "$extra"
		det_long labels "${G_LABELS[$RG]//,/, }" 6
	elif [[ $REMOTE == loaded ]]; then
		det_field github "not registered there"
	fi
	if [[ -n ${U_SVC[$i]} ]]; then
		det_field service "${U_SVST[$i]:-unknown}"
		det_field unit "${U_SVC[$i]##*/}"
	else
		det_field service "none · started by hand"
	fi
	extra=${U_VER[$i]:--}
	[[ -n $LATEST_VER && -n ${U_VER[$i]} && $LATEST_VER != "${U_VER[$i]}" ]] && extra+=" (latest $LATEST_VER)"
	det_field version "$extra"
	((${U_EPH[$i]:-0})) && det_field kind "ephemeral · one job, then gone"
	det_field folder "${U_DIR[$i]}"
	if last_job "$i"; then
		det_sub "jobs"
		det_field "last job" "${J_RES[$LJ]} · ${J_NAME[$LJ]}"
		det_rn_jobs "$i" ""
	fi
	if ! det_rn_disk "$i" && [[ -n ${U_KB[$i]} ]]; then
		kb_human "${U_KB[$i]}"
		extra=$KBH
		if [[ -n ${U_WKB[$i]} ]]; then
			kb_human "${U_WKB[$i]}"
			extra+=" · work $KBH"
		fi
		det_field size "$extra"
	fi
	[[ ${U_SVST[$i]} == missing ]] && dl_wrap "$YE" "The service file names a service the system does not know. S installs it again."
	cta_mark
	if [[ $st == running ]]; then
		dl_cta "$SWC" "$SW" "stop"
		dl_keys "R|restart" "L|logs" "v|view" "E|labels" "e|.env" "S|service" "U|upgrade" "c|clean work" "d|remove"
	else
		dl_cta "$SWC" "$SW" "start"
		dl_keys "L|logs" "v|view" "E|labels" "e|.env" "S|service" "U|upgrade" "c|clean work" "d|remove"
	fi
}

det_github() {
	local i=$1 st code=d
	rn_scope "${G_SCOPE[$i]}"
	case ${G_KIND[$i]} in
	err)
		det_head "$SC_SHORT"
		det_state r "could not be read"
		dl_wrap "$TX" "${G_NAME[$i]}"
		DL+=("")
		dl_wrap "$DI" "A repository needs admin rights on it (classic token: repo; fine-grained: Administration). An organization needs admin:org (fine-grained: Self-hosted runners)."
		cta_mark
		dl_keys "Enter|retry" "r|refresh"
		return
		;;
	empty)
		det_head "$SC_SHORT"
		det_state d "no runners registered"
		det_field url "${G_SCOPE[$i]}"
		cta_mark
		dl_keys "i|new runner"
		return
		;;
	esac
	det_head "${G_NAME[$i]}"
	st=${G_ST[$i]}
	[[ $st == online ]] && code=g
	[[ ${G_BUSY[$i]} == true ]] && st="busy · running a job" code=y
	det_state "$code" "$st"
	det_field scope "$SC_SHORT"
	det_field id "${G_ID[$i]}"
	det_field os "${G_OS[$i]:--}"
	det_long labels "${G_LABELS[$i]//,/, }" 6
	if local_of "$i"; then
		det_field here "${U_DIR[$LG]}"
	else
		det_field here "no · another machine (or removed)"
	fi
	det_gh_scope "$i"

	cta_mark
	dl_cta "$code" "${G_ST[$i]}" "view"
	dl_keys "E|labels" "m|group" "Space|mark" "d|delete the registration"
}

det_gh_scope() { # registration index : the scope's runners by state (online, busy, offline)
	local k on=0 busy=0 off=0
	for ((k = 0; k < ${#G_KIND[@]}; k++)); do
		[[ ${G_KIND[$k]} == runner && ${G_SCOPE[$k]} == "${G_SCOPE[$1]}" ]] || continue
		if [[ ${G_BUSY[$k]} == true ]]; then
			busy=$((busy + 1))
		elif [[ ${G_ST[$k]} == online ]]; then
			on=$((on + 1))
		else
			off=$((off + 1))
		fi
	done
	((on + busy + off > 1)) || return 0
	det_sub "this scope"
	det_stack runners "idle|$on|g|$on" "busy|$busy|y|$busy" "offline|$off|d|$off"
}

det_job_repo() { # job index : what the job message says (repository, workflow, run, ref, trigger)
	local i=$1 t
	det_sub "repository"
	if [[ -z ${J_REPO[i]-} ]]; then
		if ((META_KNOWN)); then
			dl_wrap "$DI" "Its worker log is gone or names no repository (the runner deletes logs after 30 days)."
		else
			det_field repo "…"
		fi
		return 0
	fi
	det_field repo "${J_REPO[i]}"
	[[ -n ${J_WF[i]-} ]] && det_field workflow "${J_WF[i]}"
	t=""
	[[ -n ${J_RNO[i]-} ]] && t="#${J_RNO[i]}"
	[[ -n ${J_ATT[i]-} && ${J_ATT[i]} != 1 ]] && t+="${t:+ · }attempt ${J_ATT[i]}"
	[[ -n ${J_RUN[i]-} ]] && t+="${t:+ · }id ${J_RUN[i]}"
	[[ -n $t ]] && det_field run "$t"
	t=${J_REF[i]-}
	[[ -n ${J_HREF[i]-} ]] && t="${J_HREF[i]} into ${J_BREF[i]:-?}"
	[[ -n $t ]] && det_field branch "$t"
	[[ -n ${J_SHA[i]-} ]] && det_field commit "${J_SHA[i]:0:12}"
	t=${J_EV[i]-}
	[[ -n ${J_ACTOR[i]-} ]] && t+="${t:+ · }by ${J_ACTOR[i]}"
	[[ -n $t ]] && det_field trigger "$t"
	if [[ -n ${J_RUN[i]-} ]]; then
		t="${J_SRV[i]:-https://github.com}/${J_REPO[i]}/actions/runs/${J_RUN[i]}"
		[[ -n ${J_ATT[i]-} && ${J_ATT[i]} != 1 ]] && t+="/attempts/${J_ATT[i]}"
		det_long url "$t" 3
	fi
	return 0
}

det_job_perf() { # job index : set-up time, steps, slowest step, exit code, live load, checkout size
	local i=$1 u=${J_U[$1]} k p n=${J_PN[$1]-} bad=0 skip=0 slow=-1 sd=-1 t r
	if [[ -n $n ]]; then
		p=${J_P0[i]}
		secs_between "${J_START[$i]}" "${P_START[p]}" && {
			dur_txt "$JD"
			det_field "set up" "$DUR"
		}
		for ((k = p; k < p + n; k++)); do
			case ${P_RES[k]} in
			Failed) bad=$((bad + 1)) ;;
			Skipped) skip=$((skip + 1)) ;;
			esac
			secs_between "${P_START[k]}" "${P_END[k]}" && ((JD > sd)) && sd=$JD slow=$k
		done
		t="$n"
		((bad)) && t+=" · $bad failed"
		((skip)) && t+=" · $skip skipped"
		det_field steps "$t"
		if ((slow >= 0 && n > 1)); then
			dur_txt "$sd"
			det_field slowest "$DUR · ${P_NAME[slow]}"
		fi
	fi
	[[ -n ${J_CODE[i]-} ]] && det_field exit "${J_CODE[i]} · the worker process"
	# The worker's process tree, while this is the runner's running job.
	if [[ ${J_RES[$i]} == running && -n ${U_LN[u]-} ]] && last_job "$u" && ((LJ == i)); then
		kb_human "${U_LRSS[u]}"
		t="${U_LN[u]} processes · mem $KBH"
		[[ -n ${U_LCPU[u]} ]] && t+=" · cpu ${U_LCPU[u]}%"
		det_field load "$t"
	fi
	r=${J_REPO[i]-}
	r=${r##*/}
	if [[ -n $r ]]; then
		for ((k = 0; k < ${#W_U[@]}; k++)); do
			[[ ${W_U[$k]} == "$u" && ${W_REPO[$k]} == "$r" ]] || continue
			kb_human "${W_KB[$k]}"
			det_field checkout "$KBH · _work/$r"
		done
	fi
	return 0
}

det_job_gh() { # job index : GitHub's record of the job (O)
	local i=$1 t
	case ${J_GH[i]-} in
	pending)
		det_sub "github"
		det_field state "asking…"
		;;
	err)
		det_sub "github"
		dl_wrap "$RE" "could not ask: ${J_GERR[i]-}"
		;;
	ok)
		det_sub "github"
		det_field result "${J_GCONC[i]:--}"
		if [[ -n ${J_GWAIT[i]-} ]]; then
			dur_txt "${J_GWAIT[i]}"
			det_field waited "$DUR · created to started"
		fi
		[[ -n ${J_GLAB[i]-} ]] && det_long labels "${J_GLAB[i]//,/, }" 4
		[[ -n ${J_GURL[i]-} ]] && det_long "job url" "${J_GURL[i]}" 3
		;;
	esac
	return 0
}

det_job_steps() { # job index : one bar per step, its duration, colored by result
	# GitHub's steps once o has read them (they include "Set up job" and
	# "Complete job"), else the worker log's.
	local i=$1 k p n=${J_PN[$1]-} t v gh=0
	local -a it=()
	if [[ ${J_GH[i]-} == ok && ${J_GSN[i]:-0} -gt 0 ]]; then
		gh=1 p=${J_GS0[i]} n=${J_GSN[i]}
	fi
	[[ -n $n ]] || return 0
	[[ $gh == 0 ]] && p=${J_P0[i]}
	if ((gh)); then det_sub "steps · github"; else det_sub "steps"; fi
	for ((k = p; k < p + n; k++)); do
		v=0
		if ((gh)); then
			gh_code "${GS_RES[k]}"
			t=${GS_RES[k]:--}
			secs_between "${GS_START[k]}" "${GS_END[k]}" && [[ ${GS_RES[k]} != skipped ]] && {
				v=$JD
				dur_txt "$JD"
				t=$DUR
			}
			it+=("${GS_NAME[k]}|$v|$t|$JC")
			continue
		fi
		job_code "${P_RES[k]}"
		t=${P_RES[k]}
		if secs_between "${P_START[k]}" "${P_END[k]}"; then
			v=$JD
			dur_txt "$JD"
			t=$DUR
			[[ ${P_RES[k]} == Skipped ]] && t=skipped
		fi
		it+=("${P_NAME[k]}|$v|$t|$JC")
	done
	det_bars 0 "${it[@]}"
}

det_job() {
	local i=$1
	det_head "${J_NAME[$i]}"
	job_code "${J_RES[$i]}"
	det_state "$JC" "${J_RES[$i]}"
	det_field runner "${U_NAME[${J_U[$i]}]:-?}"
	det_job_repo "$i"
	det_sub "timing"
	det_field started "${J_START[$i]:--}${J_START[$i]:+ UTC}"
	det_field ended "${J_END[$i]:--}${J_END[$i]:+ UTC}"
	if job_dur "$i"; then
		dur_txt "$JD"
		det_field took "$DUR"
	fi
	det_job_perf "$i"
	det_job_gh "$i"
	rn_hist "${J_U[$i]}" "${J_NAME[$i]}"
	if ((RH_N > 1)); then
		det_sub "this job on the runner"
		det_rn_jobs "${J_U[$i]}" "${J_NAME[$i]}"
	fi
	det_job_steps "$i"
	[[ ${J_RES[$i]} == unknown ]] && dl_wrap "$DI" "The log has no result for it: the runner stopped while the job ran."
	cta_mark
	dl_cta "$JC" "${J_RES[$i]}" "open the job's log"
	if [[ -n ${J_RUN[i]-} ]]; then dl_keys "O|ask GitHub" "L|the runner's log"; else dl_keys "L|the runner's log"; fi
}

det_setup() {
	local i=$1
	det_head "${V_ROWS[$i]}"
	setup_row "$i"
	case $i in
	0)
		case $GH_MODE in
		gh) det_state g "the gh command (its own login)" ;;
		token) det_state g "GH_TOKEN / GITHUB_TOKEN" ;;
		*)
			det_state y "none"
			dl_wrap "$TX" "Without it you paste the registration token GitHub shows under Settings › Actions › Runners › New self-hosted runner. With gh (gh auth login) or GH_TOKEN the tool asks for tokens itself and can list, relabel and delete registrations."
			;;
		esac
		dl_wrap "$DI" "Tokens are never stored by this tool."
		;;
	1)
		if [[ -n $LATEST_VER ]]; then
			det_state g "$LATEST_VER"
			[[ -n $LATEST_SHA ]] && det_field sha256 "${LATEST_SHA:0:16}…"
		else
			det_state d "not checked"
		fi
		det_field platform "${PLAT:-?}"
		dl_wrap "$DI" "Asks api.github.com for the newest actions/runner release. A registered runner updates itself."
		;;
	2)
		det_field folder "$RUNNERS_HOME"
		det_field adopted "${CONF_FILE##*/}"
		dl_wrap "$DI" "New runners are created here; a runner folder you already have elsewhere can be adopted."
		;;
	3)
		det_field folder "$CACHE_DIR"
		dl_wrap "$DI" "Downloaded runner packages, checked against the release's SHA-256. Safe to clear."
		;;
	4)
		det_list scopes "${T_URLS[*]}" " "
		dl_wrap "$DI" "Extra repositories or organizations listed on the GITHUB sheet, besides those of the runners here."
		;;
	5)
		if ((GD_SEEN)) && [[ $GD_ST != off ]]; then
			case $GD_ST in
			ok) [[ $GD_SC == on ]] || dl_wrap "$RE" "Its schedule is gone: nothing runs. Enter sets it up again." ;;
			changed) dl_wrap "$RE" "Its file changed since it was confirmed: nothing is removed until you confirm it again." ;;
			*) dl_wrap "$RE" "Its file cannot be read. Enter sets it up again." ;;
			esac
			gd_word "$GD_EVERY"
			[[ -n $GD_PCT ]] && det_field limit "$GD_PCT% used · looks $GW_W"
			det_long "last run" "${GD_TEXT:-none yet}" 4
			gd_late && dl_wrap "$YE" "It has not run for longer than its schedule says."
		fi
		dl_wrap "$DI" "Removes checkouts, downloaded actions and temporary files of idle runners when their volume fills up, the biggest first. Never while a job runs."
		;;
	esac
	cta_mark
	prim_label
	dl_cta "$SR_C" "$SR_ST" "$PRIM"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_runner "$GI" ;;
	1) det_github "$GI" ;;
	2) det_job "$GI" ;;
	3) det_setup "$GI" ;;
	4) det_queue "$GI" ;;
	5) det_gitlab "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("i|new" "t|start/stop" "L|logs" "d|remove" "R|restart" "S|service" "U|upgrade" "E|labels" "c|clean" "v|view" "I|adopt" "e|.env") ;;
	1) KK=("E|labels" "m|group" "Space|mark" "d|delete" "v|view" "i|new") ;;
	2) KK=("L|runner log" "v|view") ;;
	3) KK=("i|new" "I|adopt") ;;
	4) KK=("r|ask again" "i|new") ;;
	5) KK=("i|register" "T|verify" "d|unregister") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} running  ${R}${YE}●${R}${DI} busy / not set up  ${R}${DI}○ stopped  ${R}${RE}●${R}${DI} failed${R}"
		ST_P="  ● running  ● busy / not set up  ○ stopped  ● failed"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} online  ${R}${YE}●${R}${DI} busy  ${R}${DI}○ offline  ${R}${RE}●${R}${DI} error${R}"
		ST_P="  ● online  ● busy  ○ offline  ● error"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} succeeded  ${R}${YE}●${R}${DI} running / canceled  ${R}${RE}●${R}${DI} failed${R}"
		ST_P="  ● succeeded  ● running / canceled  ● failed"
		;;
	5)
		ST_C="  ${GR}●${R}${DI} running  ${R}${DI}○ stopped  ${R}${RE}●${R}${DI} down / rejected${R}"
		ST_P="  ● running  ○ stopped  ● down / rejected"
		;;
	4)
		ST_C="  ${GR}●${R}${DI} can start  ${R}${YE}●${R}${DI} all busy  ${R}${RE}●${R}${DI} no online runner${R}"
		ST_P="  ● can start  ● all busy  ● no online runner"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} ready  ${R}${YE}●${R}${DI} attention  ${R}${DI}○ nothing yet${R}"
		ST_P="  ● ready  ● attention  ○ nothing yet"
		;;
	esac
}

count_running() { # -> NRUN / NBUSY
	local i
	NRUN=0 NBUSY=0
	for ((i = 0; i < ${#U_STATE[@]}; i++)); do
		[[ ${U_STATE[$i]} == running ]] || continue
		NRUN=$((NRUN + 1))
		((${U_BUSY[$i]:-0})) && NBUSY=$((NBUSY + 1))
	done
}

sheet_counts() {
	CNP="$((COUNT - NHEAD)) shown"
	((SHEET == 0)) || return 0
	count_running
	CNP+="  ·  ${NRUN} running"
	((NBUSY)) && CNP+="  ·  ${NBUSY} busy"
	return 0
}

header_right2() { # cols -> H2 / H2P
	if ((! LOADED)); then
		H2P="runners …"
		H2="${DI}${H2P}${R}"
		return
	fi
	count_running
	H2P="${#U_DIR[@]} runners  ·  ${NRUN} running"
	if ((NRUN)); then
		H2="${DI}${#U_DIR[@]} runners  ·  ${R}${GR}${NRUN} running${R}"
	else
		H2="${DI}${H2P}${R}"
	fi
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((! LOADED)); then
		EMSG="looking for runners…"
	else
		case $SHEET in
		0) EMSG="no runners yet — i creates one" ;;
		1) if [[ $REMOTE == idle ]]; then EMSG="Enter asks GitHub"; else EMSG="nothing registered"; fi ;;
		2) EMSG="no jobs in the runners' logs" ;;
		4) case $QUEUE in idle) EMSG="Enter asks GitHub" ;; pending) EMSG="asking GitHub…" ;; *) EMSG="no job is waiting" ;; esac ;;
		5) if ((GL_OK)); then EMSG="no GitLab runner yet — i registers one"; else EMSG="only root can read its config"; fi ;;
		*) EMSG="nothing here" ;;
		esac
	fi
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
		"${B}g${R} / ${B}G${R}          first / last"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}6${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh"
		""
		"${A}runners${R}        ${B}i${R} new: download, register, service"
		"               ${B}I${R} adopt a folder ${DI}·${R} ${B}t${R} start/stop ${DI}·${R} ${B}R${R} restart"
		"               ${B}S${R} service install/remove ${DI}·${R} ${B}L${R} logs"
		"               ${B}v${R} view ${DI}·${R} ${B}e${R} edit .env ${DI}·${R} ${B}E${R} labels"
		"               ${B}U${R} upgrade ${DI}·${R} ${B}c${R} clean work and tool cache ${DI}·${R} ${B}d${R} remove"
		"${A}github${R}         ${B}E${R} labels ${DI}·${R} ${B}m${R} runner group ${DI}·${R} ${B}d${R} delete"
		"               ${B}Space${R} ${B}a${R} mark several for ${B}E${R} and ${B}m${R}"
		"${A}jobs${R}           ${B}Enter${R} the job's log ${DI}·${R} ${B}L${R} its runner's log ${DI}·${R} ${B}O${R} ask GitHub"
		"${A}setup${R}          ${B}Enter${R} runs the row"
		"${A}queue${R}          jobs that wait, and why"
		"${A}gitlab${R}         ${B}i${R} register ${DI}·${R} ${B}T${R} verify ${DI}·${R} ${B}d${R} unregister ${DI}(with gitlab-runner)${R}"
		"${A}network${R}        only GITHUB, QUEUE and your own actions ask GitHub"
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

# --- Commands the actions run -----------------------------------------------
# Each is one function so run_shown can print it and quick can run it in the
# background; cmd_label below says what it does in the user's own terms.
rn_clean() { # stdin -> stdout: log text is other programs' output; control characters show as "?"
	LC_ALL=C tr -d '\015' | LC_ALL=C tr '\000-\010\013\014\016-\037\177' '?'
}

# Another account's programs get a session of their own, without our terminal:
# in ours they could type into it (TIOCSTI), and it is root's.
rn_as_bg() { # account cmd... : in a subshell only; become cmd as that account (we are root); the environment is kept
	local u=$1 h
	shift
	[[ $u =~ $RN_NAME_RE ]] || return 1
	eval "h=~$u" # safe: the name was just checked
	export HOME=$h USER=$u LOGNAME=$u
	# No subshell around it: one that waits would hold the caller's pipe open.
	exec setsid runuser -u "$u" -- "$@"
}

rn_as() ( # account cmd... : the same, waiting for it; Ctrl-C does not reach the other session, so pass it on
	set +m # no job control: the job is no group leader, so setsid keeps its pid
	u=$1
	shift
	[[ $u =~ $RN_NAME_RE ]] || exit 1
	eval "h=~$u"
	(
		export HOME=$h USER=$u LOGNAME=$u
		exec setsid runuser -u "$u" -- "$@"
	) </dev/null &
	p=$!
	trap 'kill -TERM -- "-$p" 2>/dev/null || kill -TERM "$p" 2>/dev/null' INT TERM HUP
	wait "$p"
	rc=$?
	# A trapped signal ends the first wait early.
	while kill -0 "$p" 2>/dev/null; do
		wait "$p"
		rc=$?
	done
	exit "$rc"
)

rn_own() { # account cmd... : as the account that owns a runner folder, from root or through sudo
	local u=$1
	shift
	if ((${EUID:-1} == 0)); then rn_as "$u" "$@"; else as_root setsid -w runuser -u "$u" -- "$@"; fi
}

rn_folder_user() { # dir -> FO, the account that owns it; "" when it has no usable name
	local l
	FO=""
	l=$(LC_ALL=C ls -ld -- "$1/." 2>/dev/null)
	read -r _ _ FO _ <<<"$l"
	[[ $FO =~ $RN_NAME_RE ]] && id -u "$FO" >/dev/null 2>&1 || FO=""
	return 0
}

rn_owner() { # dir -> OWN, the account that owns it; "" for root, an unknown uid, or when we are not root on Linux
	OWN=""
	[[ $RN_OS == linux ]] && ((${EUID:-1} == 0)) || return 0
	rn_folder_user "$1"
	[[ $FO == root ]] || OWN=$FO
	return 0
}

# The one rule for everything this tool runs as root: a job can rewrite any
# file in its runner's folder, so root never runs one from there.
rn_foreign() { # dir -> 0 when an account other than root or us owns the folder
	local u
	rn_win && return 1
	[[ -O $1 ]] && return 1
	u=$(LC_ALL=C ls -ldn -- "$1/." 2>/dev/null)
	read -r _ _ u _ <<<"$u"
	[[ $u != 0 ]]
}

rn_root_bad() { # dir -> 0, with the reason printed, when we are root and it is another account's
	((${EUID:-1} == 0)) && rn_foreign "$1" || return 1
	rn_folder_user "$1"
	printf 'not run: %s belongs to %s, and root does not run files that account can change\n' "$1" "${FO:-an unknown account}"
	return 0
}

rn_unit() { # dir verb : what svc.sh does for a systemd unit, with nothing from the folder run as root
	local d=$1 verb=$2 un="" u l wd="" t re='^actions\.runner\.[A-Za-z0-9._@-]+\.service$' pre='^/[A-Za-z0-9/._@+-]+$'
	if [[ -f $d/.service && ! -L $d/.service ]]; then
		IFS= read -r un <"$d/.service"
	elif [[ -f $d/svc.sh && ! -L $d/svc.sh ]]; then
		while IFS= read -r l; do
			[[ $l == 'SVC_NAME="'*'"' ]] || continue
			un=${l#*\"}
			un=${un%\"}
			un=${un// /_}
			break
		done <"$d/svc.sh"
	fi
	[[ $un =~ $re ]] || {
		printf 'no usable service name in %s\n' "$d"
		return 1
	}
	u=$UNIT_DIR/$un
	if [[ -e $u || -L $u ]]; then
		while IFS= read -r l || [[ -n $l ]]; do
			[[ $l == WorkingDirectory=* ]] && wd=${l#WorkingDirectory=}
		done <"$u"
		[[ -n $wd && $wd -ef $d ]] || {
			printf '%s belongs to another runner (%s)\n' "$u" "${wd:-no folder}"
			return 1
		}
		[[ $verb != install ]] || {
			printf '%s exists already\n' "$u"
			return 1
		}
	elif [[ $verb == start || $verb == stop ]]; then
		printf '%s is not installed\n' "$un"
		return 1
	fi
	rn_folder_user "$d"
	case $verb in
	start | stop)
		printf 'systemctl %s %s\n' "$verb" "$un"
		as_root systemctl "$verb" "$un"
		;;
	install)
		[[ -n $FO && $FO != root ]] || {
			printf 'the account that owns %s has no usable name\n' "$d"
			return 1
		}
		[[ $d =~ $pre ]] || {
			printf 'a systemd unit needs a folder path without blanks or special characters: %s\n' "$d"
			return 1
		}
		as_root setsid -w runuser -u "$FO" -- sh -c \
			'cd "$1" && cp bin/runsvc.sh runsvc.sh && chmod 755 runsvc.sh && printf "%s\n" "$2" >.service' sh "$d" "$un" || return 1
		t=$(mktemp "${TMPDIR:-/tmp}/rn-unit.XXXXXX") || return 1
		# GitHub's bin/actions.runner.service.template, filled in.
		printf '%s\n' '[Unit]' "Description=GitHub Actions Runner (${un%.service})" 'After=network-online.target' '' \
			'[Service]' "ExecStart=$d/runsvc.sh" "User=$FO" "WorkingDirectory=$d" 'KillMode=process' \
			'KillSignal=SIGTERM' 'TimeoutStopSec=5min' '' '[Install]' 'WantedBy=multi-user.target' >"$t"
		printf 'writing %s (runs as %s)\n' "$u" "$FO"
		if as_root cp -- "$t" "$u" && as_root chmod 644 "$u" &&
			{ [[ $(getenforce 2>/dev/null) != Enforcing ]] || as_root restorecon "$u"; } &&
			as_root systemctl daemon-reload && as_root systemctl enable "$un"; then
			rm -f -- "$t"
			return 0
		fi
		rm -f -- "$t"
		as_root rm -f -- "$u"
		as_root systemctl daemon-reload
		as_root setsid -w runuser -u "$FO" -- rm -f -- "$d/.service"
		return 1
		;;
	uninstall)
		if [[ -e $u ]]; then
			printf 'removing %s\n' "$u"
			as_root systemctl stop "$un"
			as_root systemctl disable "$un" && as_root rm -f -- "$u" && as_root systemctl daemon-reload || return 1
		fi
		[[ ! -e $d/.service ]] || as_root setsid -w runuser -u "${FO:-nobody}" -- rm -f -- "$d/.service"
		;;
	*) return 2 ;;
	esac
}

rn_cfg() { # dir args... : the runner's config script, the token in the environment
	local d=$1
	shift
	[[ -z $RN_AS ]] && rn_root_bad "$d" && return 1
	(
		cd "$d" || exit 1
		# The runner reads ACTIONS_RUNNER_INPUT_<ARG> for any argument, so the
		# token never shows in a process list.
		[[ -n $RN_TOK ]] && export ACTIONS_RUNNER_INPUT_TOKEN=$RN_TOK
		((RN_ROOTOK)) && export RUNNER_ALLOW_RUNASROOT=1
		# ".\": cmd does not always search the current folder for a bare name.
		if rn_win; then
			nt_nopc cmd.exe /c '.\config.cmd' "$@"
		elif [[ -n $RN_AS ]]; then
			rn_as "$RN_AS" ./config.sh "$@"
		else
			./config.sh "$@"
		fi
	)
}

rn_svc() { # dir verb [user] : svc.sh (systemd needs root, launchd refuses it); another account's folder: rn_unit
	local d=$1
	shift
	if [[ $RN_OS == linux ]]; then
		if rn_foreign "$d"; then
			rn_unit "$d" "$1"
			return
		fi
		as_root sh -c 'cd "$1" && shift && exec ./svc.sh "$@"' sh "$d" "$@"
	else
		rn_root_bad "$d" && return 1
		(cd "$d" && ./svc.sh "$@")
	fi
}

rn_bg_start() { # dir : start a runner that has no service, detached from this terminal
	local d=$1
	rn_owner "$d"
	if [[ -n $OWN ]]; then
		# The account opens its own log: root must not follow a link in there.
		(
			set -m
			rn_as_bg "$OWN" sh -c 'cd "$1" && mkdir -p _diag && exec nohup "$1/run.sh" >>_diag/toolbox-run.log 2>&1' \
				sh "$d" >/dev/null 2>&1 </dev/null &
		)
		sleep 1
		return 0
	fi
	rn_root_bad "$d" && return 1
	mkdir -p "$d/_diag" 2>/dev/null
	((${EUID:-1} == 0)) && export RUNNER_ALLOW_RUNASROOT=1
	# set -m: its own process group, so cancelling or leaving during the sleep
	# below (bg_stop) does not end the runner.
	if rn_win; then
		(
			set -m
			cd "$d" && MSYS_NO_PATHCONV=1 exec nohup cmd.exe /c '.\run.cmd' >>_diag/toolbox-run.log 2>&1 </dev/null &
		)
	else
		(
			set -m
			cd "$d" && exec nohup "$d/run.sh" >>"$d/_diag/toolbox-run.log" 2>&1 </dev/null &
		)
	fi
	sleep 1
	return 0
}

rn_pid_here() { # pid dir : 0 when that pid still is a runner process of this folder
	local a=""
	[[ $1 =~ ^[0-9]+$ ]] || return 1
	if rn_win; then
		a=$(nt_nopc tasklist /FI "PID eq $1" /FO CSV /NH 2>/dev/null)
		[[ $a == *Runner.Listener* ]]
		return
	fi
	if [[ -r /proc/$1/cmdline ]]; then
		a=$(LC_ALL=C tr '\000' ' ' <"/proc/$1/cmdline" 2>/dev/null)
	else
		a=$(ps -p "$1" -o args= 2>/dev/null)
	fi
	[[ $a == *"$2/"* ]]
}

rn_bg_stop() { # dir pid "wrapper pids" : end a runner started by hand
	local d=$1 pid=$2 w n=0
	# A pid is not an identity: the table is as old as the last scan.
	rn_pid_here "$pid" "$d" || {
		echo "the runner's process changed since the last scan — press r"
		return 1
	}
	if rn_win; then
		nt_nopc taskkill /PID "$pid" /T /F
		return
	fi
	# The wrappers first, or run.sh would start the listener again.
	for w in $3; do
		rn_pid_here "$w" "$d" && kill -TERM "$w" 2>/dev/null
	done
	kill -TERM "$pid" 2>/dev/null || return 1
	while kill -0 "$pid" 2>/dev/null && ((n < 15)); do
		sleep 1
		n=$((n + 1))
	done
	if kill -0 "$pid" 2>/dev/null; then
		echo "still running after 15 s"
		return 1
	fi
	return 0
}

rn_ctl() { # start|stop|restart dir service pid "wrapper pids"
	local verb=$1 d=$2 svc=$3 pid=$4 wp=$5 n=0 out
	if [[ $verb == restart ]]; then
		rn_ctl stop "$d" "$svc" "$pid" "$wp" || return 1
		rn_ctl start "$d" "$svc" "" ""
		return
	fi
	if [[ -n $svc ]]; then
		if rn_win; then
			nt_nopc sc.exe "$verb" "$svc" >/dev/null || {
				echo "sc $verb failed (is this shell elevated?)"
				return 1
			}
			[[ $verb == stop ]] || return 0
			while ((n < 20)); do
				out=$(nt_nopc sc.exe query "$svc" 2>&1)
				[[ $out == *STOPPED* ]] && return 0
				sleep 1
				n=$((n + 1))
			done
			echo "the service did not stop within 20 s"
			return 1
		fi
		rn_svc "$d" "$verb"
	elif [[ $verb == start ]]; then
		rn_bg_start "$d"
	else
		rn_bg_stop "$d" "$pid" "$wp"
	fi
}

cmd_label() { # cmd... -> SHOWN, as the user would type it (sudo when it applies)
	local pre="" w
	case $1 in
	rn_cfg)
		SHOWN="${RN_AS:+runuser -u $RN_AS -- }./$CFG_SCRIPT ${*:3}    (in $2${RN_TOK:+, token in the environment})"
		return
		;;
	rn_svc)
		[[ $RN_OS == linux ]] && pre=${SUDO:+sudo }
		SHOWN="${pre}./svc.sh ${*:3}    (in $2)"
		[[ $RN_OS == linux ]] && rn_foreign "$2" && SHOWN="$3 the runner's systemd unit    ($2)"
		return
		;;
	rn_ctl)
		if [[ -n $4 ]]; then
			if rn_win; then
				SHOWN="sc $2 $4"
			else
				[[ $RN_OS == linux ]] && pre=${SUDO:+sudo }
				w=$2
				[[ $w == restart ]] && w="stop, then ${pre}./svc.sh start"
				SHOWN="${pre}./svc.sh $w    (in $3)"
				[[ $RN_OS == linux ]] && rn_foreign "$3" && SHOWN="${pre}systemctl $2 ${4##*/}"
			fi
		else
			case $2 in
			start) SHOWN="nohup ./$RUN_SCRIPT &    (in $3)" ;;
			stop) SHOWN="kill $5 $6" ;;
			*) SHOWN="kill $5 $6, then nohup ./$RUN_SCRIPT &    (in $3)" ;;
			esac
		fi
		return
		;;
	up_do)
		SHOWN="replace bin, externals and the scripts with version $3    (in $2, while no job runs)"
		return
		;;
	jit_start)
		SHOWN="./$RUN_SCRIPT &    (in $2, its configuration in the environment)"
		return
		;;
	wk_do)
		SHOWN="rm -rf --"
		for w in "${@:4}"; do [[ $w == *[!A-Za-z0-9._-]* ]] && SHOWN+=" '"${w//\'/\'\\\'\'}\' || SHOWN+=" $w"; done
		SHOWN+="    (in $3, while no job runs)"
		return
		;;
	gl_reg)
		pre=""
		[[ $GL_CFG == /etc/* ]] && pre=${SUDO:+sudo }
		SHOWN="${pre}gitlab-runner register --non-interactive ${*:2}    (token in the environment)"
		return
		;;
	gl_unreg | gl_verify)
		pre=""
		[[ $GL_CFG == /etc/* ]] && pre=${SUDO:+sudo }
		SHOWN="${pre}gitlab-runner verify"
		[[ $1 == gl_unreg ]] && SHOWN="${pre}gitlab-runner unregister --name '$2'"
		return
		;;
	wk_rest)
		SHOWN="${SUDO:+sudo }rm -rf -- $2/$WK_TRASH.*"
		return
		;;
	as_root)
		pre=${SUDO:+sudo }
		shift
		;;
	w_root | r_root)
		if [[ $1 == w_root ]] && writable "$2"; then
			:
		elif [[ $1 == r_root && -r $2 ]]; then
			:
		else
			pre=${SUDO:+sudo }
		fi
		shift 2
		[[ $1 == sh && $2 == -c && $3 == 'rm -rf'* ]] && {
			SHOWN="${pre}rm -rf -- '$5'/*"
			return
		}
		;;
	esac
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&]* | "") SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
		*) SHOWN+="$w " ;;
		esac
	done
	SHOWN=${SHOWN% }
}

# --- Guards -----------------------------------------------------------------
# Nothing is deleted unless it is a real folder, deep enough, and not the
# home folder, the toolbox or something above them.
phys_dir() { # dir -> PH, its physical path; 1 when it cannot be entered
	PH=$(CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P) && [[ -n $PH ]]
}

guard_dir() { # dir -> 0 when it may be deleted or emptied; GW says why not
	local d=$1 p h t slashes min=2 nc=0 bad=0
	GW=""
	[[ -d $d && ! -L $d ]] || {
		GW="not a real folder (missing, or a link)"
		return 1
	}
	phys_dir "$d" || {
		GW="cannot be entered"
		return 1
	}
	p=$PH
	rn_win && min=3
	slashes=${p//[!\/]/}
	((${#slashes} >= min)) || {
		GW="too close to the top of the disk"
		return 1
	}
	h=$HOME
	phys_dir "$HOME" && h=$PH
	t=${SCRIPT_DIR%/*}
	t=${t%/*}
	[[ $RN_OS == linux ]] || {
		shopt -q nocasematch || {
			shopt -s nocasematch
			nc=1
		}
	}
	if [[ $p == "$h" || $h == "$p"/* ]]; then
		GW="it is your home folder or above it"
		bad=1
	elif [[ $p == "$t" || $t == "$p"/* || $p == "$t"/* ]]; then
		GW="it is part of the toolbox"
		bad=1
	fi
	((nc)) && shopt -u nocasematch
	return $bad
}

guard_runner_dir() { # dir : guard_dir, and it must look like a runner folder
	guard_dir "$1" || return 1
	[[ -e $1/config.sh || -e $1/config.cmd ]] && [[ -d $1/bin ]] && return 0
	GW="it does not look like a runner folder (no config script, no bin)"
	return 1
}

# --- Actions ----------------------------------------------------------------
need_loaded() {
	((LOADED)) && return 0
	toast "still looking for runners…" "$YE"
	return 1
}

sel_runner() { # -> RI, the selected runner (sheet 01; a job's runner on 03); toast otherwise
	need_loaded || return 1
	action_busy && return 1
	case $SHEET in
	0) sel_gi && RI=$GI && return 0 ;;
	1) sel_gi && local_of "$GI" && RI=$LG && return 0 ;;
	2) sel_gi && RI=${J_U[$GI]} && [[ -n ${U_DIR[$RI]:-} ]] && return 0 ;;
	esac
	toast "select a runner on the RUNNERS sheet first" "$YE"
	return 1
}

configured() { # runner index : 0 when registered, else a toast
	case ${U_STATE[$1]} in
	new) toast "${U_NAME[$1]} is not registered yet — Enter registers it" "$YE" ;;
	broken) toast "${U_NAME[$1]}: the folder holds no runner" "$RE" ;;
	*) return 0 ;;
	esac
	return 1
}

RN_ADMIN=""   # elevation never changes within a process: `net session` asked once
win_admin() { # Windows services need an elevated shell; 0 when fine
	rn_win || return 0
	if [[ -z $RN_ADMIN ]]; then
		busy_note "checking for an elevated shell…"
		RN_ADMIN=0
		nt_is_admin && RN_ADMIN=1
		toast "" ""
	fi
	((RN_ADMIN)) && return 0
	toast "a Windows service needs an elevated shell — run Git Bash as administrator" "$RE"
	return 1
}

do_ctl() { # start | stop | restart
	local verb=$1 i d svc open=0
	sel_runner || return
	i=$RI
	configured "$i" || return
	d=${U_DIR[$i]} svc=${U_SVC[$i]}
	if [[ $verb != start && ${U_STATE[$i]} != running ]]; then
		toast "${U_NAME[$i]} is not running" "$YE"
		return
	fi
	if [[ $verb == start && ${U_STATE[$i]} == running ]]; then
		toast "${U_NAME[$i]} is already running" "$YE"
		return
	fi
	if [[ -n $svc ]]; then
		win_admin || return
		[[ $RN_OS == linux ]] && needs_sudo && open=1
		[[ ${U_SVST[$i]} == missing ]] && {
			toast "its service is not installed — S installs it" "$YE"
			return
		}
	elif [[ $verb != start && -z ${U_PID[$i]} ]]; then
		toast "no process found for ${U_NAME[$i]} — press r" "$YE"
		return
	fi
	[[ $verb != start ]] && ((${U_BUSY[$i]:-0})) && open=1
	if ((! open)); then
		local ing=starting
		[[ $verb == stop ]] && ing=stopping
		[[ $verb == restart ]] && ing=restarting
		quick "$ing ${U_NAME[$i]}…" "${U_NAME[$i]}: $verb done" \
			rn_ctl "$verb" "$d" "$svc" "${U_PID[$i]}" "${U_WP[$i]}"
		return
	fi
	term_open "${verb} — ${U_NAME[$i]}"
	if [[ $verb != start ]] && ((${U_BUSY[$i]:-0})); then
		printf '  %sA job is running on this runner. Stopping now fails that job.%s\n\n' "$YE" "$R"
		confirm_yes "  ${verb} it anyway? [y/N] " || {
			printf '  cancelled — nothing changed.\n'
			term_close "cancelled"
			return
		}
		printf '\n'
	fi
	if run_shown rn_ctl "$verb" "$d" "$svc" "${U_PID[$i]}" "${U_WP[$i]}"; then
		term_close "${U_NAME[$i]}: $verb done" "$GR"
	else
		term_close "${U_NAME[$i]}: $verb failed" "$RE"
	fi
}

do_toggle() { # t
	sel_runner || return
	case ${U_STATE[$RI]} in
	new) do_register ;;
	running) do_ctl stop ;;
	*) do_ctl start ;;
	esac
}

svc_possible() { # runner index -> 0 when a service can be installed here; SP_WHY otherwise
	SP_WHY=""
	case $RN_OS in
	windows)
		SP_WHY="on Windows the service is chosen when the runner is registered (elevated shell)"
		return 1
		;;
	linux)
		[[ -d /run/systemd/system ]] || {
			SP_WHY="the runner's service script needs systemd, which is not running here"
			return 1
		}
		;;
	esac
	[[ -e ${U_DIR[$1]}/svc.sh ]] || {
		SP_WHY="no svc.sh in the folder (the runner writes it when it is registered)"
		return 1
	}
	return 0
}

svc_user() { # dir -> SU, the account a Linux service runs as: us, or as root the folder's owner
	if ((${EUID:-1} == 0)); then
		rn_owner "$1"
		SU=${OWN:-root}
		return
	fi
	if rn_foreign "$1"; then
		rn_folder_user "$1"
		SU=$FO
		return
	fi
	SU=${USER:-}
	[[ -n $SU ]] || SU=$(id -un 2>/dev/null)
}

do_service() { # S : install the service, or remove it
	local i d
	sel_runner || return
	i=$RI
	configured "$i" || return
	d=${U_DIR[$i]}
	if [[ -n ${U_SVC[$i]} && ${U_SVST[$i]} != missing ]]; then
		rn_win && {
			toast "remove the runner (d) to remove its Windows service" "$YE"
			return
		}
		term_open "Service — ${U_NAME[$i]}"
		printf '  service : %s (%s)\n\n  Removing it stops the runner; it will no longer start at boot.\n  The registration and the folder stay.\n\n' \
			"${U_SVC[$i]##*/}" "${U_SVST[$i]}"
		((${U_BUSY[$i]:-0})) && printf '  %sA job is running: it will fail.%s\n\n' "$YE" "$R"
		confirm_yes "  Remove the service? [y/N] " || {
			printf '  cancelled — nothing changed.\n'
			term_close "cancelled"
			return
		}
		printf '\n'
		run_shown rn_svc "$d" stop
		if run_shown rn_svc "$d" uninstall; then
			term_close "${U_NAME[$i]}: service removed" "$GR"
		else
			term_close "${U_NAME[$i]}: could not remove the service" "$RE"
		fi
		return
	fi
	svc_possible "$i" || {
		toast "$SP_WHY" "$YE"
		return
	}
	term_open "Service — ${U_NAME[$i]}"
	printf '  The runner becomes a service: it starts at boot and restarts when it stops.\n'
	if [[ $RN_OS == linux ]]; then
		svc_user "$d"
		printf '  It runs as %s (systemd unit, needs root to install).\n' "$SU"
	else
		printf '  It runs as you (a launchd agent, starts when you log in).\n'
	fi
	printf '\n'
	confirm_yes "  Install the service? [y/N] " || {
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	}
	printf '\n'
	if [[ ${U_STATE[$i]} == running && -n ${U_PID[$i]} ]]; then
		printf '  Stopping the copy started by hand first.\n\n'
		run_shown rn_ctl stop "$d" "" "${U_PID[$i]}" "${U_WP[$i]}" || {
			term_close "could not stop ${U_NAME[$i]}" "$RE"
			return
		}
	fi
	if svc_install "$d"; then
		term_close "${U_NAME[$i]}: service installed and started" "$GR"
	else
		term_close "${U_NAME[$i]}: service install failed" "$RE"
	fi
}

svc_install() { # dir : install + start (in the open terminal)
	if [[ $RN_OS == linux ]]; then
		svc_user "$1"
		run_shown rn_svc "$1" install "$SU" || return 1
	else
		run_shown rn_svc "$1" install || return 1
	fi
	run_shown rn_svc "$1" start
}

newest_log() { # dir prefix -> NL, the newest _diag/<prefix>_*.log; 1 when none
	local -a f=("$1"/_diag/"$2"_*.log)
	[[ -e ${f[0]} ]] || return 1
	NL=${f[$((${#f[@]} - 1))]}
}

rn_follow() { # file... : their new lines until Ctrl-C
	r_root "$1" tail -n 50 -f "$@" | rn_clean
}

do_logs() { # L : the running job's log, else the runner's, opened at its newest lines
	local i d
	local -a files=()
	sel_runner || return
	i=$RI d=${U_DIR[$i]}
	newest_log "$d" Runner && files+=("$NL")
	((${U_BUSY[$i]:-0})) && newest_log "$d" Worker && files+=("$NL")
	if ((${#files[@]} == 0)); then
		toast "${U_NAME[$i]} has no logs yet (it never ran)" "$YE"
		return
	fi
	d=${files[${#files[@]} - 1]}
	term_open "Logs — ${U_NAME[$i]} — ${d##*/}"
	PB_FOLLOW=(rn_follow "${files[@]}")
	page_file "$d" end
	term_close
}

show_runner() { # runner index : the plain report behind v
	local i=$1 d=${U_DIR[$1]} f
	printf 'runner   %s\nfolder   %s\nstate    %s\n' "${U_NAME[$i]}" "$d" "${U_STATE[$i]}"
	printf 'scope    %s\ngroup    %s\nversion  %s\nagent id %s\n' "${U_URL[$i]:--}" "${U_POOL[$i]:--}" \
		"${U_VER[$i]:--}" "${U_ID[$i]:--}"
	if [[ -n ${U_SVC[$i]} ]]; then
		printf 'service  %s (%s)\n' "${U_SVC[$i]}" "${U_SVST[$i]}"
		if [[ $RN_OS == linux ]] && command -v systemctl >/dev/null 2>&1; then
			printf '\n--- systemctl status ---\n'
			systemctl status "${U_SVC[$i]}" --no-pager 2>&1 | rn_clean
		fi
	else
		printf 'service  none\n'
	fi
	for f in .env .path; do
		[[ -r $d/$f ]] || continue
		printf '\n--- %s ---\n' "$f"
		rn_clean <"$d/$f"
	done
	if newest_log "$d" Runner; then
		printf '\n--- %s (last 80 lines) ---\n' "${NL##*/}"
		tail -n 80 "$NL" 2>&1 | rn_clean
	fi
}

show_github() { # github row : what GitHub says about one registration, in full
	rn_scope "${G_SCOPE[$1]}" || return 1
	printf 'runner   %s\nscope    %s\nid       %s\n\n' "${G_NAME[$1]}" "$SC_URL" "${G_ID[$1]}"
	rn_api GET "$SC_HOST" "$SC_API/actions/runners/${G_ID[$1]}" 2>&1 | LC_ALL=C awk "$UT_FLAT_AWK" | rn_clean
}

do_view() { # v
	need_loaded || return
	action_busy && return
	sel_gi || return
	case $SHEET in
	0)
		term_open "View — ${U_NAME[$GI]}"
		page show_runner "$GI"
		term_close
		;;
	1)
		[[ ${G_KIND[$GI]} == runner ]] || {
			activate
			return
		}
		term_open "GitHub — ${G_NAME[$GI]}"
		page show_github "$GI"
		term_close
		;;
	2) do_joblog ;;
	3) activate ;;
	esac
}

do_joblog() { # Enter on a job: the worker's log of that job
	local i u d end f pick="" stamp
	sel_gi || return
	action_busy && return
	i=$GI u=${J_U[$i]} d=${U_DIR[$u]:-}
	[[ -n $d ]] || return
	# A worker log is named after the second it started. The job's log is the
	# last one that started before the job ended (one job at a time).
	end=${J_END[$i]}
	end=${end//[-:]/}
	end=${end/ /-}
	for f in "$d"/_diag/Worker_*.log; do
		[[ -e $f ]] || continue
		stamp=${f##*/Worker_}
		stamp=${stamp%-utc.log}
		[[ -z $end || ! $stamp > $end ]] && pick=$f
	done
	if [[ -z $pick ]]; then
		toast "no worker log left for this job (the runner keeps them 30 days)" "$YE"
		return
	fi
	term_open "Job — ${J_NAME[$i]//[[:cntrl:]]/?}"
	page_file "$pick"
	term_close
}

GHJ_K="" # the job index the running ghjob asks about

do_ghjob() { # O on a job: GitHub's own record (waited, steps, labels, link)
	local i h r
	if [[ $SHEET != 2 ]]; then
		not_here O "GitHub's record of a job, on the JOBS sheet"
		return
	fi
	sel_gi || return
	action_busy && return
	i=$GI r=${J_REPO[i]-}
	h=${J_SRV[i]:-https://github.com}
	h=${h#*://}
	h=${h%%/*}
	# Everything below goes into an API path: only the shapes GitHub uses.
	if [[ ! $r =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ || ! ${J_RUN[i]-} =~ ^[0-9]+$ ||
		! ${J_ATT[i]:-1} =~ ^[0-9]+$ || ! $h =~ ^[A-Za-z0-9.-]+(:[0-9]+)?$ ]]; then
		toast "no run id for this job: its worker log is gone or names none" "$YE"
		return
	fi
	case $JOB in
	"") ;;
	sizes | meta)
		[[ $JOB == sizes ]] && WANT_SIZES=1
		[[ $JOB == meta ]] && WANT_META=1
		bg_stop
		;;
	*)
		toast "wait — ${BUSY_MSG}" "$YE"
		return
		;;
	esac
	GHJ_K=$i
	J_GH[i]=pending
	JOB=ghjob
	BUSY_MSG="asking GitHub about ${J_NAME[$i]}…"
	bg_start rn_ghjob "$h" "repos/$r/actions/runs/${J_RUN[i]}/attempts/${J_ATT[i]:-1}/jobs?per_page=100" \
		"${J_NAME[$i]}" "${U_NAME[${J_U[$i]}]:-}" || {
		JOB=""
		J_GH[i]=""
	}
}

do_env() { # e : the .env file the runner (and its jobs) start with
	local i f
	sel_runner || return
	i=$RI
	configured "$i" || return
	f=${U_DIR[$i]}/.env
	term_open "Edit — ${U_NAME[$i]}/.env"
	printf '  KEY=value lines; the runner reads them when it starts.\n\n'
	gate "edit $f" || {
		term_close
		return
	}
	[[ -e $f ]] || : >"$f" 2>/dev/null
	edit_file "$f"
	case $? in
	0)
		if [[ ${U_STATE[$i]} == running ]]; then
			term_close ".env saved — R restarts ${U_NAME[$i]} to apply it" "$GR"
		else
			term_close ".env saved" "$GR"
		fi
		;;
	1) term_close ".env unchanged" ;;
	*) term_close "could not edit .env" "$RE" ;;
	esac
}

ok_labels() { # "a,b" -> 0 when every label is plain; OL = cleaned list
	local l re='^[A-Za-z0-9._-]+$'
	local -a parts
	OL=""
	IFS=', ' read -ra parts <<<"$1"
	for l in "${parts[@]}"; do
		[[ -n $l ]] || continue
		[[ $l =~ $re ]] || return 1
		OL+="${OL:+,}$l"
	done
	return 0
}

do_labels() { # E : the custom labels of a registration (through the API)
	local url id name cur="" ans body l out
	need_loaded || return
	action_busy && return
	sel_gi || return
	case $SHEET in
	0)
		configured "$GI" || return
		url=${U_URL[$GI]} id=${U_ID[$GI]} name=${U_NAME[$GI]}
		remote_of "$GI" && cur=${G_LABELS[$RG]}
		;;
	1)
		[[ ${G_KIND[$GI]} == runner ]] || return
		url=${G_SCOPE[$GI]} id=${G_ID[$GI]} name=${G_NAME[$GI]} cur=${G_LABELS[$GI]}
		;;
	*)
		not_here E "labels belong to a runner"
		return
		;;
	esac
	if [[ -z $id ]] || ! rn_scope "$url"; then
		toast "$name has no registration id" "$YE"
		return
	fi
	if [[ $GH_MODE == none ]]; then
		toast "labels are changed through the GitHub API — needs gh or GH_TOKEN" "$YE"
		return
	fi
	term_open "Labels — $name"
	[[ -n $cur ]] && printf '  now     : %s\n' "${cur//,/, }"
	printf '  Custom labels only (self-hosted, the OS and the architecture stay).\n'
	printf '  The list you type replaces the custom labels; "-" removes them all.\n\n'
	ask ans "  Labels, comma separated (Enter cancels): "
	if [[ -z $ans ]]; then
		printf '  cancelled — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	[[ $ans == - ]] && ans=""
	if ! ok_labels "$ans"; then
		printf '  %sLabels may hold letters, digits, dot, dash and underscore.%s\n' "$RE" "$R"
		term_close "labels not changed" "$RE"
		return
	fi
	body='{"labels":['
	for l in ${OL//,/ }; do body+="\"$l\","; done
	body="${body%,}]}"
	printf '\n  %s$ PUT %s/actions/runners/%s/labels  %s%s\n\n' "$DI" "$SC_API" "$id" "$body" "$R"
	gate "set the labels of $name on GitHub" || {
		term_close
		return
	}
	if out=$(rn_api PUT "$SC_HOST" "$SC_API/actions/runners/$id/labels" "$body" 2>&1); then
		printf '  %s✔ done%s\n' "$GR" "$R"
		term_close "$name: labels set" "$GR"
	else
		printf '%s\n' "$out" | rn_clean | tail -n 3
		term_close "$name: labels not changed" "$RE"
	fi
}

conf_forget() { # dir : drop it from runners.conf
	local line tmp=$CONF_FILE.tmp.$$
	[[ -r $CONF_FILE ]] || return 0
	gate "remove $1 from $CONF_FILE" || return 1
	: >"$tmp" 2>/dev/null || return 1
	while IFS= read -r line || [[ -n $line ]]; do
		rn_expand "$line"
		[[ $RP == "$1" || (-n $RP && $RP -ef $1) ]] && continue
		printf '%s\n' "${line%$'\r'}" >>"$tmp"
	done <"$CONF_FILE"
	mv -f "$tmp" "$CONF_FILE"
}

# The click paths are the ones in GitHub's docs ("Adding" / "Removing
# self-hosted runners", read 2026-12-15); an enterprise has no settings link there.
scope_page() { # after rn_scope -> PG_URL, the scope's runner settings; PG_WAY, how to click there; PG_WHO may
	PG_URL=$SC_URL/settings/actions/runners
	PG_WAY="Settings › Actions › Runners"
	PG_WHO="a repository admin"
	case $SC_KIND in
	orgs)
		PG_URL=https://$SC_HOST/organizations/${SC_API#orgs/}/settings/actions/runners
		PG_WHO="an organization owner"
		;;
	enterprises)
		PG_URL=$SC_URL
		PG_WAY="Policies › Actions › Runners"
		PG_WHO="an enterprise owner"
		;;
	esac
}

ask_token() { # registration|remove url -> TOK (from the API, else pasted); 1 when none
	local kind=$1 ans
	gate "ask GitHub for a $kind token" || return 1
	printf '  Asking GitHub for a %s token… ' "$kind"
	if rn_token "$kind" "$2"; then
		printf '%sok%s\n' "$GR" "$R"
		return 0
	fi
	printf '%sno%s\n  %s%s%s\n\n' "$YE" "$R" "$DI" "${TOK_ERR//[[:cntrl:]]/?}" "$R"
	rn_scope "$2"
	scope_page
	printf '  As %s, open\n  %s\n  (%s)\n' "$PG_WHO" "$PG_URL" "$PG_WAY"
	if [[ $kind == registration ]]; then
		printf '  New runner › New self-hosted runner: copy the token from the "config" line.\n  It expires after one hour.\n\n'
		ans="  Registration token (hidden, Enter cancels): "
	else
		printf '  Click the runner, then Remove, and copy the token from the command it shows.\n\n'
		ans="  Removal token (hidden, Enter = none): "
	fi
	ask_secret TOK "$ans"
	TOK=${TOK%$'\r'}
	TOK=${TOK//[[:space:]]/}
	[[ -n $TOK ]]
}

do_remove() { # d
	need_loaded || return
	action_busy && return
	case $SHEET in
	0) sel_gi && remove_runner "$GI" ;;
	1) sel_gi && remove_registration "$GI" ;;
	5) do_gl_remove ;;
	*) not_here d "remove works on runners and registrations" ;;
	esac
}

remove_runner() { # runner index
	local i=$1 d=${U_DIR[$1]} n=${U_NAME[$1]} ans st=${U_STATE[$1]} flag=()
	term_open "Remove — $n"
	printf '  folder : %s\n' "$d"
	if [[ $st == broken ]]; then
		printf '\n  The folder holds no runner. It is only taken off the list.\n\n'
		if confirm_yes "  Forget it? [y/N] "; then
			conf_forget "$d"
			term_close "$n forgotten" "$GR"
		else
			term_close "cancelled"
		fi
		return
	fi
	if [[ $st != new ]]; then
		printf '  scope  : %s\n\n' "${U_URL[$i]}"
		printf '  1. stop it%s\n  2. take the registration off GitHub\n  3. optionally delete the folder\n\n' \
			"${U_SVC[$i]:+ and remove its service}"
		((${U_BUSY[$i]:-0})) && printf '  %sA job is running on it: that job fails.%s\n\n' "$YE" "$R"
		ask ans "  Type the runner's name to go on: "
		if [[ $ans != "$n" ]]; then
			printf '  not the same — nothing changed.\n'
			term_close "cancelled"
			return
		fi
		printf '\n'
		if [[ -n ${U_SVC[$i]} ]] && ! rn_win; then
			[[ ${U_SVST[$i]} == missing ]] || {
				run_shown rn_svc "$d" stop
				run_shown rn_svc "$d" uninstall
			}
		elif [[ $st == running && -z ${U_SVC[$i]} && -n ${U_PID[$i]} ]]; then
			run_shown rn_ctl stop "$d" "" "${U_PID[$i]}" "${U_WP[$i]}" || {
				term_close "$n is still running — nothing removed" "$RE"
				return
			}
		fi
		if ask_token remove "${U_URL[$i]}"; then
			RN_TOK=$TOK
		else
			printf '\n  Without a token only the local registration can go; GitHub then keeps\n  an offline entry (delete it on the GITHUB sheet or on the website).\n\n'
			confirm_yes "  Remove the local registration only? [y/N] " || {
				printf '  stopped here — the runner is still registered.\n'
				term_close "$n: not removed" "$YE"
				return
			}
			flag=(--local)
		fi
		printf '\n'
		rn_owner "$d"
		RN_AS=$OWN RN_ROOTOK=0
		[[ -z $OWN ]] && ((${EUID:-1} == 0)) && RN_ROOTOK=1
		run_shown rn_cfg "$d" remove "${flag[@]}"
		ans=$?
		RN_AS="" RN_ROOTOK=0
		RN_TOK="" TOK=""
		if ((ans != 0)); then
			term_close "$n: the runner refused to unregister — see its output" "$RE"
			return
		fi
	fi
	printf '\n'
	if ! guard_runner_dir "$d"; then
		printf '  The folder stays: %s.\n' "$GW"
		conf_forget "$d"
		term_close "$n unregistered (folder kept)" "$GR"
		return
	fi
	if confirm_yes "  Delete the folder $d too? [y/N] "; then
		printf '\n'
		run_shown w_root "$d" rm -rf -- "$d"
		if [[ -e $d ]] && needs_sudo && confirm_yes "  Some files belong to another user. Delete them with sudo? [y/N] "; then
			run_shown as_root rm -rf -- "$d"
		fi
		conf_forget "$d"
		if [[ -e $d ]]; then
			term_close "$n unregistered — part of the folder is still there" "$YE"
		else
			term_close "$n removed" "$GR"
		fi
	elif [[ ${U_SRC[$i]} == conf ]]; then
		# An adopted folder is only on the list because runners.conf names it.
		conf_forget "$d"
		term_close "$n taken off the list (folder kept)" "$GR"
	elif [[ $st == new ]]; then
		term_close "$n: folder kept"
	else
		term_close "$n unregistered (folder kept — it shows as not set up)" "$GR"
	fi
}

remove_registration() { # github row
	local i=$1 n ans out
	[[ ${G_KIND[$i]} == runner ]] || return 0
	n=${G_NAME[$i]}
	if local_of "$i"; then
		toast "$n lives on this machine — remove it on the RUNNERS sheet (d)" "$YE"
		return
	fi
	rn_scope "${G_SCOPE[$i]}" || return
	term_open "Delete registration — $n"
	printf '  scope  : %s\n  status : %s\n\n' "$SC_URL" "${G_ST[$i]}"
	printf '  GitHub forgets this runner. If its machine still exists, the runner there\n  stops getting jobs and must be registered again.\n\n'
	[[ ${G_BUSY[$i]} == true ]] && printf '  %sIt is running a job right now.%s\n\n' "$YE" "$R"
	ask ans "  Type the runner's name to delete it: "
	if [[ $ans != "$n" ]]; then
		printf '  not the same — nothing changed.\n'
		term_close "cancelled"
		return
	fi
	printf '\n  %s$ DELETE %s/actions/runners/%s%s\n\n' "$DI" "$SC_API" "${G_ID[$i]}" "$R"
	gate "delete the registration of $n on GitHub" || {
		term_close
		return
	}
	if out=$(rn_api DELETE "$SC_HOST" "$SC_API/actions/runners/${G_ID[$i]}" 2>&1); then
		printf '  %s✔ done%s\n' "$GR" "$R"
		term_close "$n: registration deleted" "$GR"
	else
		printf '%s\n' "$out" | rn_clean | tail -n 3
		term_close "$n: not deleted" "$RE"
	fi
}

# --- New runner: questions, package, registration ---------------------------
W_URL="" W_NAME="" W_LABELS="" W_GROUP="" W_EPH=0 W_REPLACE=0 W_SVC=0
W_N=1      # how many runners; more than one are named <W_NAME>-1 … -N
W_HOST=""  # the host part of the default name
DEPS_RUN=0 # installdependencies.sh ran in this session of the wizard
PKG=""

wiz_cancel() { # message
	printf '  %s\n' "${1:-cancelled — nothing changed.}"
	RN_TOK="" TOK=""
	term_close "${2:-cancelled}" "${3:-}"
}

name_here() { # name [scope url] -> 0 when a runner registered from this machine has it
	local i
	for i in "${!U_DIR[@]}"; do
		[[ ${U_STATE[$i]} != new && ${U_STATE[$i]} != broken && ${U_NAME[$i]} == "$1" ]] || continue
		[[ -z ${2:-} || ${U_URL[$i]%/} == "$2" ]] && return 0
	done
	return 1
}

wiz_live() { # form hook: a group only where GitHub has them, the names it will make
	local x
	form_off W_GROUP 1
	FORM_NOTES=()
	if [[ $W_KIND == just-in-time ]]; then x=1; else x=0; fi
	form_off W_REPLACE "$x"
	form_off W_SVC "$x"
	((! x)) || form_note "GitHub sends its registration at the start; it runs in the background and is gone after one job."
	if [[ -n $where ]] && rn_scope "$where"; then
		[[ $SC_KIND == repos ]] || form_off W_GROUP 0
		form_note "$SC_URL"
	fi
	if [[ $W_N =~ ^[1-9][0-9]?$ ]] && ((W_N > 1)); then
		x=${W_NAME:-$W_HOST}
		form_note "named $x-1 to $x-$W_N"
	fi
	[[ -z $wn ]] || form_note "$wn"
}

wiz_check() { # form check -> W_URL, OL (the labels)
	local x re='^[A-Za-z0-9._-]{1,64}$'
	rn_scope "$where" || {
		form_bad where "owner/repo, an organization or a full URL"
		return 1
	}
	W_URL=$SC_URL
	[[ $W_N =~ ^[1-9][0-9]?$ ]] || {
		form_bad W_N "a number from 1 to 99"
		return 1
	}
	x=${W_NAME:-$name}
	((W_N > 1)) && x=${W_NAME:-$W_HOST}
	[[ $x =~ $re ]] && ((W_N == 1 || ${#x} <= 61)) || {
		form_bad W_NAME "letters, digits, dot, dash and underscore (at most 64)"
		return 1
	}
	ok_labels "$W_LABELS" || {
		form_bad W_LABELS "labels hold letters, digits, dot, dash and underscore"
		return 1
	}
	[[ $W_KIND != just-in-time || $GH_MODE != none ]] || {
		form_bad W_KIND "just-in-time needs gh or GH_TOKEN"
		return 1
	}
	[[ $W_GROUP != *[[:cntrl:]]* ]] || {
		form_bad W_GROUP "no control characters"
		return 1
	}
}

wiz_ask() { # default-name [1 = ask how many] -> W_*; 1 when cancelled
	local name=$1 where can=0 wn=""
	W_URL="" W_NAME="" W_LABELS="" W_GROUP=Default W_EPH=0 W_JIT=0 W_KIND="" W_REPLACE=n W_SVC=n W_N=1
	case $RN_OS in
	linux) [[ -d /run/systemd/system ]] && can=1 ;;
	macos) can=1 ;;
	windows) nt_is_admin && can=1 ;;
	esac
	if ((! can)); then
		if rn_win; then
			wn="No Windows service: that needs an elevated shell (Run as administrator)."
		else
			wn="No service here (no systemd): the runner is started in the background."
		fi
	fi
	form_new
	form_add where "repo or org" text "${SCOPES[0]:-}" "owner/repo, an organization's name, or a full URL"
	[[ -n ${2:-} ]] && form_add W_N "how many" text 1 "each takes one job at a time"
	form_add W_NAME name text "" "empty = $name${2:+; several are numbered -1, -2, …}"
	form_add W_LABELS "extra labels" text "" "comma separated, optional"
	form_add W_GROUP "runner group" text Default
	form_add W_KIND kind pick "" "the last two take one job, then unregister; just-in-time needs no token page" "stays|ephemeral|just-in-time"
	form_add W_REPLACE replace yn n "a runner of the same name on GitHub, if there is one"
	((can)) && form_add W_SVC service yn y "starts at boot, restarts by itself"
	form_run Continue wiz_check wiz_live || return 1
	if ((W_N > 1)); then W_NAME=${W_NAME:-$W_HOST}; else W_NAME=${W_NAME:-$name}; fi
	W_LABELS=$OL
	[[ $SC_KIND == repos ]] && W_GROUP=""
	case $W_KIND in ephemeral) W_EPH=1 ;; just-in-time) W_JIT=1 W_SVC=n W_REPLACE=n ;; esac
	if [[ $W_REPLACE == y ]]; then W_REPLACE=1; else W_REPLACE=0; fi
	if [[ $W_SVC == y ]]; then W_SVC=1; else W_SVC=0; fi
	return 0
}

wiz_summary() { # dir
	local name=$W_NAME
	((W_N > 1)) && name="$W_NAME-1 … $W_NAME-$W_N"
	printf '\n  scope    : %s\n  name     : %s\n  folder   : %s\n  labels   : %s\n' "$W_URL" "$name" "$1" \
		"self-hosted, OS, architecture${W_LABELS:+, ${W_LABELS//,/, }}"
	[[ -n $W_GROUP ]] && printf '  group    : %s\n' "$W_GROUP"
	if [[ -n $RN_AS ]]; then
		printf '  account  : %s' "$RN_AS"
		((RN_MK)) && printf ' (will be created)'
		((RN_DOCK)) && printf ' (joins the docker group)'
		printf '\n'
	fi
	((W_EPH)) && printf '  kind     : ephemeral\n'
	if ((W_JIT)); then printf '  kind     : just-in-time, one job\n'; elif ((W_SVC)); then printf '  start    : as a service\n'; else printf '  start    : in the background, by hand (t)\n'; fi
	printf '\n'
}

pkg_get() { # -> PKG, the runner package for this platform (cached, checksum checked); 1 on failure
	local info tag ver sha ext=tar.gz f url
	local -a have
	PKG=""
	rn_win && ext=zip
	[[ -n $PLAT && $PLAT != *- ]] || {
		printf '  %sUnknown platform (%s): no runner package for it.%s\n' "$RE" "${PLAT:-?}" "$R"
		return 1
	}
	printf '  Asking GitHub for the newest runner release… '
	if info=$(rn_latest "$PLAT") && IFS='|' read -r tag ver sha <<<"$info" && [[ -n $ver ]]; then
		printf '%s%s%s\n' "$GR" "$ver" "$R"
		LATEST_VER=$ver LATEST_SHA=$sha
	else
		printf '%sno answer%s\n' "$YE" "$R"
		have=("$CACHE_DIR"/actions-runner-"$PLAT"-*."$ext")
		f=${have[$((${#have[@]} - 1))]}
		if [[ -f $f && -f $f.ok ]]; then
			printf '  Using the package already downloaded: %s\n' "${f##*/}"
			PKG=$f
			return 0
		fi
		printf '  %sNo release information and no downloaded package.%s\n' "$RE" "$R"
		return 1
	fi
	f=$CACHE_DIR/actions-runner-$PLAT-$ver.$ext
	if [[ -f $f && -f $f.ok ]]; then
		printf '  Package already downloaded and checked: %s\n' "${f##*/}"
		PKG=$f
		return 0
	fi
	mkdir -p "$CACHE_DIR" 2>/dev/null || {
		printf '  %sCannot create %s%s\n' "$RE" "$CACHE_DIR" "$R"
		return 1
	}
	url="https://github.com/actions/runner/releases/download/v$ver/actions-runner-$PLAT-$ver.$ext"
	printf '\n'
	run_shown curl -fL --progress-bar -o "$f.part" "$url" || {
		rm -f -- "$f.part"
		return 1
	}
	rn_sha256 "$f.part"
	if [[ -n $sha && -n $SHA ]]; then
		if [[ $SHA != "$sha" ]]; then
			rm -f -- "$f.part"
			printf '  %s✖ SHA-256 does not match the release (%s…). Nothing was unpacked.%s\n' "$RE" "${SHA:0:16}" "$R"
			return 1
		fi
		printf '  %s✔ SHA-256 matches the release%s\n' "$GR" "$R"
	else
		printf '  %sThe package could not be checked (%s).%s\n' "$YE" \
			"$([[ -z $sha ]] && echo "the release lists no checksum for $PLAT" || echo "no sha256sum / shasum here")" "$R"
		confirm_yes "  Use it unchecked? [y/N] " || {
			rm -f -- "$f.part"
			return 1
		}
	fi
	mv -f -- "$f.part" "$f" && : >"$f.ok"
	PKG=$f
}

pkg_unpack() { # dir
	local d=$1 wt
	mkdir -p "$d" || return 1
	if ! rn_win; then
		# -o: the files are ours, not the uid GitHub packed them with.
		run_shown tar -xzof "$PKG" -C "$d"
		return
	fi
	if command -v unzip >/dev/null 2>&1; then
		run_shown unzip -q -o "$PKG" -d "$d"
		return
	fi
	wt=${SYSTEMROOT:-C:/Windows}/System32/tar.exe
	if [[ -x $wt ]] && command -v cygpath >/dev/null 2>&1; then
		run_shown "$wt" -xf "$(cygpath -w "$PKG")" -C "$(cygpath -w "$d")"
		return
	fi
	printf '  %sNo unzip and no Windows tar.exe to unpack the package.%s\n' "$RE" "$R"
	return 1
}

acct_make() { # the account chosen in wiz_acct: create it, join docker; 1 on failure
	[[ -n $RN_AS ]] || return 0
	if ((RN_MK)); then
		run_shown useradd --create-home --shell /bin/bash "$RN_AS" || return 1
		RN_MK=0
	fi
	if ((RN_DOCK)); then
		run_shown usermod -aG docker "$RN_AS" || return 1
		RN_DOCK=0
	fi
	return 0
}

acct_give() { # dir : hand the folder to the runner's account; 1 when it cannot use it
	[[ -n $RN_AS ]] || return 0
	rn_owner "$1"
	if [[ $OWN != "$RN_AS" ]]; then
		guard_runner_dir "$1" || {
			printf '  %s%s: %s%s\n' "$RE" "$1" "$GW" "$R"
			return 1
		}
		run_shown chown -Rh "$RN_AS:" "$1" || return 1
	fi
	rn_as "$RN_AS" test -x "$1" && return 0
	printf '  %s%s cannot enter %s: a folder above it is closed to that account.%s\n' "$RE" "$RN_AS" "$1" "$R"
	return 1
}

wiz_apply() { # dir -> 0 registered (and started); WZ says how it ended
	local d=$1 rc
	local -a args=(--unattended --url "$W_URL" --name "$W_NAME" --work _work)
	[[ -n $W_LABELS ]] && args+=(--labels "$W_LABELS")
	[[ -n $W_GROUP ]] && args+=(--runnergroup "$W_GROUP")
	((W_EPH)) && args+=(--ephemeral)
	((W_REPLACE)) && args+=(--replace)
	rn_win && ((W_SVC)) && args+=(--runasservice)
	WZ=""
	acct_give "$d" || {
		TOK=""
		WZ="the folder could not be given to $RN_AS"
		return 1
	}
	if ((W_JIT)); then
		jit_apply "$d"
		return
	fi
	RN_TOK=$TOK
	run_shown rn_cfg "$d" "${args[@]}"
	rc=$?
	if ((rc != 0 && ! DEPS_RUN)) && [[ $RN_OS == linux && -x $d/bin/installdependencies.sh ]]; then
		if rn_foreign "$d"; then
			printf '\n  If the lines above name missing libraries: delete this folder and create\n  the runner with i, which installs them before %s gets the folder.\n' "${RN_AS:-the account}"
		elif printf '\n  If the lines above name missing libraries, the runner ships a script\n  that installs them.\n\n' &&
			confirm_yes "  Run bin/installdependencies.sh as root and try again? [y/N] "; then
			printf '\n'
			run_shown as_root "$d/bin/installdependencies.sh" && {
				run_shown rn_cfg "$d" "${args[@]}"
				rc=$?
			}
		fi
	fi
	RN_TOK="" TOK=""
	((rc == 0)) || {
		WZ="registration failed"
		return 1
	}
	WZ="$W_NAME registered"
	printf '\n'
	if ((W_SVC)); then
		rn_win && {
			WZ+=" as a service"
			return 0
		}
		if svc_install "$d"; then WZ+=" and running as a service"; else WZ+=" — the service step failed (S tries again)"; fi
	else
		local ans=y
		if ((W_N == 1)); then
			ask ans "  Start it now, in the background? [Y/n] "
		fi
		if [[ $ans != [nN]* ]]; then
			run_shown rn_ctl start "$d" "" "" "" && WZ+=" and started"
		fi
	fi
	return 0
}

wiz_acct() { # default : root on Linux picks the account of the runner -> RN_AS RN_MK RN_DOCK, RN_ROOTOK; 1 when cancelled
	local ans
	command -v runuser >/dev/null 2>&1 && command -v setsid >/dev/null 2>&1 || {
		wiz_cancel "runuser or setsid (util-linux) is missing: run this as a normal account instead." "runuser or setsid is missing" "$RE"
		return 1
	}
	printf '  You are root. The runner gets an account of its own: jobs run as that\n  account, not as root.\n\n'
	ask ans "  Account: " "$1"
	[[ $ans =~ $RN_NAME_RE ]] || {
		wiz_cancel "not an account name: ${ans//[[:cntrl:]]/?}"
		return 1
	}
	if [[ $ans == root ]]; then
		printf '  %sEvery job would then run as root (RUNNER_ALLOW_RUNASROOT).%s\n' "$YE" "$R"
		confirm_yes "  Run this runner as root? [y/N] " || {
			wiz_cancel "cancelled — use a normal account for runners."
			return 1
		}
		RN_ROOTOK=1
		return 0
	fi
	RN_AS=$ans
	if ! id -u "$RN_AS" >/dev/null 2>&1; then
		confirm_yes "  There is no account $RN_AS. Create it? [y/N] " || {
			wiz_cancel
			return 1
		}
		RN_MK=1
	fi
	if grep -q '^docker:' /etc/group 2>/dev/null && [[ " $(id -nG "$RN_AS" 2>/dev/null) " != *" docker "* ]]; then
		printf '  Jobs that use Docker need the docker group. %sIts members can become root\n  on this machine: say yes only when you trust the workflows.%s\n' "$YE" "$R"
		confirm_yes "  Add $RN_AS to the docker group? [y/N] " && RN_DOCK=1
	fi
	printf '\n'
	return 0
}

wiz_pre() { # [default account] : the checks before any question; 1 (terminal already closed) when it cannot go on
	local c
	for c in curl; do
		command -v "$c" >/dev/null 2>&1 || {
			wiz_cancel "$c is not installed — it downloads the runner." "curl is missing" "$RE"
			return 1
		}
	done
	RN_ROOTOK=0 RN_AS="" RN_MK=0 RN_DOCK=0 DEPS_RUN=0
	if [[ $RN_OS == linux ]] && ((${EUID:-1} == 0)); then
		wiz_acct "${1:-ghrunner}"
		return
	fi
	if ! rn_win && ((${EUID:-1} == 0)); then
		printf '  %sYou are root. GitHub'"'"'s runner refuses to run as root unless told to\n  (RUNNER_ALLOW_RUNASROOT): every job would then run as root.%s\n\n' "$YE" "$R"
		confirm_yes "  Run this runner as root? [y/N] " || {
			wiz_cancel "cancelled — use a normal account for runners."
			return 1
		}
		RN_ROOTOK=1
		printf '\n'
	fi
	return 0
}

new_one() { # name -> 0 when that runner is set up; WZ says how it ended
	local d=$RUNNERS_HOME/$1
	if [[ ! -e $d ]]; then
		if ! pkg_unpack "$d"; then
			[[ -d $d ]] && guard_dir "$d" && rm -rf -- "$d"
			WZ="unpacking failed — the folder was removed"
			return 1
		fi
		printf '\n'
		# Before the folder changes hands: root runs nothing another account can edit.
		if [[ $RN_OS == linux ]] && ((${EUID:-1} == 0 && ! DEPS_RUN)); then
			run_shown "$d/bin/installdependencies.sh" ||
				printf '  %sSome libraries were not installed; registering may fail.%s\n' "$YE" "$R"
			DEPS_RUN=1
			printf '\n'
		fi
	fi
	W_NAME=$1
	wiz_apply "$d" && return 0
	[[ -d $d ]] || return 1
	printf '\n  The folder %s holds the unpacked runner.\n' "$d"
	if guard_runner_dir "$d" && confirm_yes "  Delete it again? [y/N] "; then
		rm -rf -- "$d"
	fi
	return 1
}

do_new() { # i : new runners from nothing
	local d def n=1 k base tok ok=0 bad=0 fresh=0
	local -a todo=() report=()
	need_loaded || return
	action_busy && return
	term_open "New runner"
	wiz_pre || return
	def=${HOSTNAME:-runner}
	def=${def%%.*}
	def=${def//[!A-Za-z0-9._-]/-}
	W_HOST=$def
	while [[ -e $RUNNERS_HOME/$def ]] || name_here "$def"; do
		n=$((n + 1))
		def="$W_HOST-$n"
	done
	wiz_ask "$def" 1 || {
		wiz_cancel
		return
	}
	base=$W_NAME
	d=$RUNNERS_HOME/$base
	if ((W_N == 1)); then
		if [[ -e $d ]]; then
			wiz_cancel "$d exists already — pick another name, or register that folder (Enter on its row)." "name taken" "$YE"
			return
		fi
		if name_here "$base" "$W_URL"; then
			wiz_cancel "$base is registered from this machine already — pick another name." "name taken" "$YE"
			return
		fi
		todo=("$base")
		fresh=1
	else
		printf '\n'
		for ((k = 1; k <= W_N; k++)); do
			n=$base-$k
			d=$RUNNERS_HOME/$n
			if name_here "$n" "$W_URL" || [[ -e $d/.runner ]]; then
				printf '  %s is set up already — skipped.\n' "$n"
				report+=("$n: set up already, skipped")
			elif [[ ! -e $d ]]; then
				todo+=("$n")
				fresh=1
			elif [[ -e $d/$CFG_SCRIPT ]]; then
				todo+=("$n")
			else
				printf '  %s%s is in the way — skipped.%s\n' "$YE" "$d" "$R"
				report+=("$n: its folder holds something else, skipped")
			fi
		done
		d=$RUNNERS_HOME/$base-N
		((${#todo[@]})) || {
			wiz_cancel "nothing to create." "nothing to create" "$YE"
			return
		}
	fi
	wiz_summary "$d"
	((W_JIT)) || ask_token registration "$W_URL" || {
		wiz_cancel "no token — nothing was created."
		return
	}
	tok=$TOK
	printf '\n'
	confirm_yes "  Download, unpack and register? [y/N] " || {
		wiz_cancel
		return
	}
	printf '\n'
	if ((fresh)); then
		pkg_get || {
			wiz_cancel "no runner package — nothing was created." "no runner package" "$RE"
			return
		}
		printf '\n'
	fi
	acct_make || {
		wiz_cancel "the account $RN_AS could not be set up — no runner was created." "account not set up" "$RE"
		return
	}
	[[ -d $RUNNERS_HOME ]] || mkdir -p "$RUNNERS_HOME"
	for n in "${todo[@]}"; do
		if ((bad)); then
			report+=("$n: not tried")
			continue
		fi
		((W_N > 1)) && printf '\n  %s%s%s\n\n' "$B" "$n" "$R"
		TOK=$tok
		if new_one "$n"; then ok=$((ok + 1)); else bad=1; fi
		report+=("$n: ${WZ#"$n "}")
	done
	tok="" TOK="" RN_TOK=""
	if ((W_N > 1)); then
		printf '\n  Result\n'
		printf '    %s\n' "${report[@]}"
		WZ="$ok of ${#todo[@]} runners set up"
	fi
	if ((bad)); then term_close "$WZ" "$RE"; else term_close "$WZ" "$GR"; fi
}

do_register() { # Enter on a folder that is unpacked but not registered
	local i d
	sel_runner || return
	i=$RI d=${U_DIR[$i]}
	[[ ${U_STATE[$i]} == new ]] || return
	term_open "Register — ${U_NAME[$i]}"
	printf '  folder : %s\n\n' "$d"
	rn_owner "$d"
	wiz_pre "$OWN" || return
	wiz_ask "${d##*/}" || {
		wiz_cancel
		return
	}
	wiz_summary "$d"
	((W_JIT)) || ask_token registration "$W_URL" || {
		wiz_cancel "no token — nothing changed."
		return
	}
	printf '\n'
	confirm_yes "  Register it? [y/N] " || {
		wiz_cancel
		return
	}
	printf '\n'
	acct_make || {
		wiz_cancel "the account $RN_AS could not be set up — nothing was registered." "account not set up" "$RE"
		return
	}
	if wiz_apply "$d"; then term_close "$WZ" "$GR"; else term_close "$WZ" "$RE"; fi
}

do_adopt() { # I : list a runner folder that lives somewhere else
	local ans d
	need_loaded || return
	action_busy && return
	term_open "Adopt a runner folder"
	printf '  A folder that already holds GitHub'"'"'s runner (it has %s).\n  It is only added to the list; nothing in it changes.\n\n' "$CFG_SCRIPT"
	ask ans "  Folder (Enter cancels): "
	if [[ -z $ans ]]; then
		wiz_cancel
		return
	fi
	ans=${ans#[\"\']}
	ans=${ans%[\"\']}
	rn_win && command -v cygpath >/dev/null 2>&1 && [[ $ans == [A-Za-z]:* ]] && ans=$(cygpath -u "$ans")
	rn_expand "$ans"
	d=$RP
	if [[ ! -d $d ]] || ! phys_dir "$d"; then
		wiz_cancel "not a folder: ${d//[[:cntrl:]]/?}" "not a folder" "$RE"
		return
	fi
	d=$PH
	if [[ ! -e $d/config.sh && ! -e $d/config.cmd ]]; then
		wiz_cancel "no runner in $d (no config.sh / config.cmd)." "not a runner folder" "$RE"
		return
	fi
	rn_dirs
	local k
	for k in "${RN_DIRS[@]}"; do
		if [[ $k -ef $d ]]; then
			wiz_cancel "$d is on the list already." "already listed" "$YE"
			return
		fi
	done
	gate "add $d to $CONF_FILE" || {
		term_close
		return
	}
	if printf '%s\n' "$d" >>"$CONF_FILE" 2>/dev/null; then
		printf '  %s✔ added to %s%s\n' "$GR" "${CONF_FILE##*/}" "$R"
		term_close "${d##*/} adopted" "$GR"
	else
		wiz_cancel "cannot write $CONF_FILE" "not saved" "$RE"
	fi
}

# --- SETUP rows -------------------------------------------------------------
do_access() { # row 1: what GitHub says about the login in use
	term_open "GitHub access"
	case $GH_MODE in
	gh)
		printf '  Using the gh command.\n\n'
		run_read gh auth status
		;;
	token)
		printf '  Using GH_TOKEN / GITHUB_TOKEN (the token itself is never shown).\n\n  %s$ GET user%s\n\n' "$DI" "$R"
		local out
		if out=$(rn_api GET "$GH_DEFAULT_HOST" user 2>&1) && rn_jget "$out" login; then
			printf '  %s✔ logged in as %s%s\n' "$GR" "${JV//[[:cntrl:]]/?}" "$R"
		else
			printf '%s\n' "$out" | rn_clean | tail -n 2
			printf '  %s(an installation or fine-grained token may still work for its repositories)%s\n' "$DI" "$R"
		fi
		;;
	*)
		printf '  No GitHub access is set up. Two ways:\n\n'
		printf '    gh auth login                 (the GitHub CLI keeps the login)\n'
		printf '    export GH_TOKEN=…             (a token, for this shell only)\n\n'
		printf '  A repository needs admin rights on it (classic token: repo scope;\n  fine-grained: Administration read/write). An organization needs\n  admin:org (fine-grained: Self-hosted runners read/write).\n\n'
		printf '  Without either you can still create runners: the tool asks you to\n  paste the registration token from the repository'"'"'s settings page.\n'
		;;
	esac
	term_close
}

do_latest() {
	if [[ -n $JOB && $JOB != sizes && $JOB != meta ]]; then
		toast "wait — ${BUSY_MSG}" "$YE"
		return
	fi
	[[ $JOB == sizes ]] && WANT_SIZES=1
	[[ $JOB == meta ]] && WANT_META=1
	bg_stop
	JOB=latest
	BUSY_MSG="asking GitHub for the latest release…"
	bg_start rn_latest "$PLAT" || JOB=""
}

do_cache() {
	local f n=0
	local -a names=() files=("$CACHE_DIR"/actions-runner-*)
	[[ -e ${files[0]} ]] || {
		toast "the download cache is empty" "$MU"
		return
	}
	term_open "Download cache"
	printf '  folder : %s\n\n' "$CACHE_DIR"
	for f in "${files[@]}"; do
		[[ $f == *.ok ]] && continue
		names+=("${f##*/}")
		n=$((n + 1))
	done
	((n)) && printf '    %s\n' "${names[@]}" | act_list
	printf '\n  Runner packages; a new runner downloads its package again.\n\n'
	if confirm_yes "  Delete $n file(s)? [y/N] " && gate "delete $n file(s) in $CACHE_DIR"; then
		rm -f -- "${files[@]}"
		CACHE_KB=0
		term_close "cache cleared" "$GR"
	else
		term_close "cancelled"
	fi
}

do_scopes() { # the watched scopes (targets.conf): add or remove
	local ans i tmp
	term_open "Watched scopes"
	printf '  Repositories and organizations listed on the GITHUB sheet besides those\n  of the runners on this machine.\n'
	while :; do
		targets_load
		printf '\n'
		if ((${#T_URLS[@]} == 0)); then
			printf '    (none)\n'
		else
			for ((i = 0; i < ${#T_URLS[@]}; i++)); do printf '    %2d  %s\n' "$((i + 1))" "${T_URLS[$i]}"; done
		fi
		printf '\n  owner/repo, an organization or a URL adds one · a number removes it\n'
		ask ans "  Add or remove (Enter goes back): "
		[[ -n $ans ]] || break
		gate "change $TARGETS_FILE ($ans)" || continue
		if [[ $ans =~ ^[0-9]+$ ]]; then
			((ans >= 1 && ans <= ${#T_URLS[@]})) || continue
			tmp=$TARGETS_FILE.tmp.$$
			: >"$tmp" 2>/dev/null || break
			for ((i = 0; i < ${#T_URLS[@]}; i++)); do
				((i == ans - 1)) || printf '%s\n' "${T_URLS[$i]}" >>"$tmp"
			done
			mv -f "$tmp" "$TARGETS_FILE"
		elif rn_scope "$ans"; then
			for i in "${T_URLS[@]}"; do [[ $i == "$SC_URL" ]] && continue 2; done
			printf '%s\n' "$SC_URL" >>"$TARGETS_FILE" 2>/dev/null ||
				printf '  %scannot write %s%s\n' "$RE" "$TARGETS_FILE" "$R"
		else
			printf '  %snot a repository, organization or URL%s\n' "$RE" "$R"
		fi
	done
	TERM_NOWAIT=1
	term_close
}

# --- Keys -------------------------------------------------------------------
activate() { # Enter / o / second click
	need_loaded || return
	if ! sel_gi; then
		case $SHEET in
		0) do_new ;;
		1) want_remote ;;
		4) want_queue ;;
		5) do_gl_new ;;
		*) start_scan "refreshed" ;;
		esac
		return
	fi
	case $SHEET in
	0)
		case ${U_STATE[$GI]} in
		broken) do_view ;;
		*) do_toggle ;;
		esac
		;;
	1)
		case ${G_KIND[$GI]} in
		runner) do_view ;;
		empty) do_new ;;
		*) want_remote ;;
		esac
		;;
	2) do_joblog ;;
	4) want_queue ;;
	5) do_gl_verify ;;
	3)
		action_busy && return
		case $GI in
		0) do_access ;;
		1) do_latest ;;
		2) do_adopt ;;
		3) do_cache ;;
		4) do_scopes ;;
		5) do_guard ;;
		esac
		;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	local before=$SHEET
	sheet_ev
	case $? in
	0)
		# GITHUB and QUEUE ask GitHub the first time they are shown, never before.
		if ((SHEET == 1 && before != 1)) && [[ $REMOTE == idle ]] && ((LOADED)); then want_remote; fi
		if ((SHEET == 4 && before != 4)) && [[ $QUEUE == idle ]] && ((LOADED)); then want_queue; fi
		return 0
		;;
	1) return 1 ;;
	esac
	case "$EV" in
	KEY:i) if ((SHEET == 5)); then do_gl_new; else do_new; fi ;;
	KEY:T) if ((SHEET == 5)); then do_gl_verify; else not_here T "verifies the runners on the GITLAB sheet"; fi ;;
	KEY:I) do_adopt ;;
	KEY:t) do_toggle ;;
	KEY:R) do_ctl restart ;;
	KEY:S) do_service ;;
	KEY:U) do_upgrade ;;
	KEY:L) do_logs ;;
	KEY:O) do_ghjob ;;
	KEY:v) do_view ;;
	KEY:e) do_env ;;
	KEY:E) if ((NMARK)); then do_labels_many; else do_labels; fi ;;
	KEY:m) do_group ;;
	"KEY: ") toggle_mark ;;
	KEY:a) mark_all ;;
	KEY:c) do_clean ;;
	KEY:d) do_remove ;;
	KEY:r)
		action_busy || {
			toast "" ""
			[[ $SHEET == 1 || $REMOTE == loaded ]] && WANT_REMOTE=1
			((SHEET == 4)) && WANT_REMOTE=1 WANT_QUEUE=1
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'runners: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'runners: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'runners: ./cli.sh runners --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="RUNNERS"
	TUI_DWG="RUN-021"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	targets_load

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
	--clean-idle) # what the disk guard's schedule starts
		clean_idle
		exit $?
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	[a-z]*)
		if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
			printf 'runners: actions need lib/tui.sh from the toolbox\n' >&2
			exit 2
		fi
		act_cli runners "$@"
		exit $?
		;;
	*)
		printf 'runners: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
