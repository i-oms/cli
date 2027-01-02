#!/usr/bin/env bash
# ============================================================================
#  PROCESS MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Processes, CPU and memory, trees, apps, signals and priorities.
#  Sheets 01 top  02 tree  03 apps (grouped by name)  04 system  05 groups
#         (cgroups)  06 crashes (killed for memory, core dumps)  07 rules
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–7  a sheet
#         Enter  actions menu · apps: show its processes · system: open row
#         K kill (TERM, wait, then KILL); a zombie: its parent  x any signal
#         t pause/resume  N renice  C CPUs  I I/O priority  T kill the tree
#         H threads  D trace (strace / gdb)  f follow a subtree  v view
#         Space mark (top, apps) / fold (tree)  a mark all / unfold all
#         S sort: cpu · memory · i/o · swap · files · pid · name · cpu time
#         m only mine  p kernel/system  w what was running at a time (metrics)
#         crashes: d delete dumps  c delete old ones · rules: i e d, E file,
#         t check them on a schedule
#         A auto-refresh off/2/5/10 s  r refresh  / find  ? help  s settings
#         q quit (toolbox: q/b back, Q quit all)
#  Flags  -l / --list   system summary + top processes; --list --json: all, JSON
#         --check [rules | NAME…]   lib/check.sh: rules, files, oom, pressure
#         -h / --help   this text
#  Env    PROC_BACKEND=linux|bsd|win|winlite  PROC_REFRESH=0|2|5|10 (5; 10 win)
#         PROC_RULES=FILE  PROC_OOM_HOURS=24 (how long --check reports a kill)
#  Needs  ps + /proc (Linux), ps + sysctl (macOS), powershell.exe or
#         tasklist.exe (Windows); sudo for other users' processes
#  Config settings.conf and watch.conf (the rules) next to this script
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Process Manager needs bash."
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

# Shared TUI runtime, the shared socket parser (ports of a process) and the
# shared process-ending helpers (lib/procs.sh, with the ports tool), all
# resolved from this script. --list works without any of them (no ports
# then); the TUI needs lib/tui.sh and lib/procs.sh.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
PT_LIB="${SCRIPT_DIR}/../../lib/ports.sh"
PK_LIB="${SCRIPT_DIR}/../../lib/procs.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
# shellcheck source=../../lib/ports.sh
[[ -r $PT_LIB ]] && . "$PT_LIB"
# shellcheck source=../../lib/procs.sh
[[ -r $PK_LIB ]] && . "$PK_LIB"
# The --check contract and the scheduler.
for _l in check sched; do
	# shellcheck source=/dev/null
	[[ -r $SCRIPT_DIR/../../lib/$_l.sh ]] && . "$SCRIPT_DIR/../../lib/$_l.sh"
done
# lib/procs.sh asks this backend whether the Windows process table is in use.
PK_WIN_FN=pr_wbk

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_tmo() { shift && "$@"; }
[[ -n ${_UT_LIB_LOADED:-} ]] || ut_now() { UT_AT=$(date +%s); }

# --- State ------------------------------------------------------------------
SHEETS=7 # 0 top  1 tree  2 apps  3 system  4 groups  5 crashes  6 rules
SHEET=0
SEL_MEM=(0 0 0 0 0 0 0)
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
TUI_NAME="Process Manager"
SUBTITLE="processes, resources, signals"
SHEET_FULL=(TOP TREE APPS SYSTEM GROUPS CRASHES RULES)
SHEET_ABBR=(TOP TRE APP SYS GRP CRS RUL)
SHEET_COUNTED=(1 1 1 0 0 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="actions"
MARKS=" "
NMARK=0
MARK_ACT="K kill all"
F_MK=()

BK=pending # pending | linux | bsd | win | winlite | none
BK_NOTE=""
LOADED=0
JOB="" # scan | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 "" "" 0 0)
LAST_SCAN=0
LAST_FULL=0
NSCAN=0
ME=${USER:-${LOGNAME:-${USERNAME:-}}}
MYPID=$$ # this tool's pid as the process table shows it (Windows: winpid)
case ${PROC_REFRESH:-5} in 0 | 2 | 5 | 10) AUTO=${PROC_REFRESH:-5} ;; *) AUTO=5 ;; esac
IDLE_EVERY=0
((AUTO > 0)) && IDLE_EVERY=1
STATE_DIR=""
HIST_N=30 # samples kept per process for the sparkline

SORT_T=c  # top / tree: c cpu · m memory · i i/o · w swap · f files · p pid · n name · t cpu time
SORT_A=c  # apps: c cpu · m memory · n name · k count
MINE=0    # m: only my processes
SHOW_K=0  # p: kernel threads (Linux) / the idle process (Windows)
FOLLOW="" # f: pid whose subtree is shown
FSET=" "  # indices in the followed subtree
COLL=" "  # tree: pids folded

# Processes (one per index of the last scan)
X_PID=() X_PPID=() X_USER=() X_CPU=() X_MEM=() X_RSS=() X_ET=() X_ST=()
X_NICE=() X_THR=() X_K=() X_ACC=() X_COMM=() X_ARGS=()
# Apps (grouped by command name)
A_NAME=() A_N=() A_CPU=() A_RSS=() A_MEM=() A_PIDS=()
# Orders from the scan (space-separated indices)
ORD_c="" ORD_m="" ORD_p="" ORD_n="" ORD_t="" ORD_i="" ORD_w="" ORD_f=""
ORD_ac="" ORD_am="" ORD_an="" ORD_ak=""
# Tree (built in the parent from the last scan)
T_ORD=() T_PFX=()
# System
SY_NCPU=0 SY_LOAD="" SY_MT=0 SY_MA=0 SY_ST=0 SY_SF=0 SY_UP=0 SY_CPU=0
SY_NP=0 SY_NR=0 SY_NZ=0 SY_NS=0 SY_NT=0 SY_NU=0
H_SCPU="" H_SMEM=""
SY_NOW=0        # the clock of the last scan (drawing never asks for the time)
V_ROWS=("CPU" "Memory" "Swap" "Load" "Uptime" "Processes" "Top CPU" "Top memory"
	"CPU pressure" "Memory pressure" "I/O pressure")
V_ORD="0 1 2 3 8 9 10 4 5 6 7"
PSI_cpu="" PSI_memory="" PSI_io="" # some10|some60|some300|full60|full300, tenths of a percent
VARS="" # indirect lookup variables made by scan_apply (unset on the next one)
XVARS=""
XTVARS="" # _XT_<pid>: swap, files, i/o (not read on every scan)
OVARS=""  # _ON_<name>: how often the kernel killed it for memory
# cgroups
G_PATH=() G_MEM=() G_MAX=() G_PEAK=() G_OOM=() G_CPU=() G_QUO=() G_PIDS=()
G_LOADED=0 G_ROOT="" G_VER=""
# Killed for memory (newest first) and core dumps
O_T=() O_PID=() O_NM=() O_KB=() O_CG=() O_SC=() O_LIM=()
O_SRC=""   # journal | dmesg | denied | none | "" (not read yet)
O_ROOT=0   # 1: the user let sudo read the kernel log
CO_T=() CO_SZ=() CO_MODE=() CO_UID=() CO_PID=() CO_NM=() CO_F=()
CO_WHERE="" CO_NOTE=""
ROW_X=99999 # the row of a sheet that is no item: kernel log, schedule
ROW_W=99998 # crashes: where dumps go
CO_AT=100000 # crashes: dump i is row CO_AT + i
# Watch rules (watch.conf: kind|name|limit|minutes)
WATCH_FILE=${PROC_RULES:-"${SCRIPT_DIR}/watch.conf"}
WATCH_STATE="${WATCH_FILE%.conf}.state"
PR_TAG=cli-toolbox-proc-watch
RU_KIND=() RU_NAME=() RU_LIM=() RU_MIN=() RU_V=() RU_ST=() RU_SINCE=() RU_LAST=()
RU_HEAD="" RU_BAD=0
RU_SCHED="" RU_EVERY="" RU_CH="" # on | off | na | "" (not asked yet)

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21
SHEET_JUMP=""

# --- Small helpers (tool-local: --list runs without lib/tui.sh) ---------------
pr_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}
pr_wbk() { [[ $BK == win || $BK == winlite ]]; } # the Windows process table is in use
wcmd() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }

pr_backend() { # -> BK
	case ${PROC_BACKEND:-} in linux | bsd | win | winlite)
		BK=$PROC_BACKEND
		return 0
		;;
	esac
	if pr_win; then
		if command -v powershell.exe >/dev/null 2>&1; then BK=win; else BK=winlite; fi
	elif [[ -r /proc/self/stat ]]; then
		BK=linux
	elif command -v ps >/dev/null 2>&1; then
		BK=bsd
	else
		BK=none
		BK_NOTE="no ps and no /proc"
	fi
}

pr_mypid() { # -> MYPID as it appears in the process table
	MYPID=$$
	if pr_win && [[ -r /proc/$$/winpid ]]; then
		read -r MYPID </proc/$$/winpid || MYPID=$$
	fi
}

pr_state_dir() { # -> STATE_DIR (per run, holds the previous CPU snapshot)
	[[ -n $STATE_DIR && -d $STATE_DIR ]] && return 0
	STATE_DIR="${TMPDIR:-/tmp}/cli-toolbox-proc.$$"
	mkdir -p "$STATE_DIR" 2>/dev/null || {
		STATE_DIR=""
		return 1
	}
}

pr_kb() { # KB -> KBX ("12K", "3.4M", "1.2G")
	local kb=${1:-0}
	if ((kb < 1024)); then
		KBX="${kb}K"
	elif ((kb < 1048576)); then
		KBX="$((kb / 1024)).$(((kb % 1024) * 10 / 1024))M"
	else
		KBX="$((kb / 1048576)).$(((kb % 1048576) * 10 / 1048576))G"
	fi
}

pr_dur() { # seconds -> DUR ("3d 4h", "2h 5m", "4m 10s", "9s")
	local s=${1:-0}
	((s < 0)) && s=0
	if ((s >= 86400)); then
		DUR="$((s / 86400))d $((s % 86400 / 3600))h"
	elif ((s >= 3600)); then
		DUR="$((s / 3600))h $((s % 3600 / 60))m"
	elif ((s >= 60)); then
		DUR="$((s / 60))m $((s % 60))s"
	else
		DUR="${s}s"
	fi
}

pr_pct() { # tenths -> PCT ("12.3%")
	local t=${1:-0}
	PCT="$((t / 10)).$((t % 10))%"
}

pr_cputime() { # centiseconds -> CT ("1:02:03", "4:05.12")
	local cs=${1:-0} s
	((cs < 0)) && cs=0
	s=$((cs / 100))
	if ((s >= 3600)); then
		printf -v CT '%d:%02d:%02d' $((s / 3600)) $((s % 3600 / 60)) $((s % 60))
	else
		printf -v CT '%d:%02d.%02d' $((s / 60)) $((s % 60)) $((cs % 100))
	fi
}

pr_short() { # name -> SN (".exe" dropped)
	SN=${1%.exe}
	SN=${SN%.EXE}
	[[ -n $SN ]] || SN="?"
}

pr_safe() { # text -> SK, usable inside a variable name
	SK=${1//[^A-Za-z0-9_]/_}
}

pr_stword() { # state letter -> SW (word) and SC (dot code), for index $2
	local c=${X_CPU[$2]:-0}
	case $1 in
	Z*) SW=zombie SC=r ;;
	T* | t*) SW=stopped SC=y ;;
	D*) SW="disk wait" SC=y ;;
	R*) SW=running SC=g ;;
	I*) SW=idle SC=d ;;
	S*) SW=sleeping SC=d ;;
	*) SW=running SC=d ;;
	esac
	local v="_XF_${X_PID[$2]:-}" # files near the limit
	[[ -n ${!v:-} && $SC != r ]] && SC=y
	if [[ $SC != r && $SC != y ]]; then
		if ((c >= 800)); then
			SC=r
		elif ((c >= 250)); then
			SC=y
		elif ((c > 0)); then
			SC=g
		fi
	fi
	if [[ $1 == - ]]; then # Windows has no state letter
		if [[ $SC == d ]]; then SW=idle; else SW=active; fi
	fi
	return 0
}

# --- Collecting (background job; forks are fine here) ------------------------
# Every backend prints raw "R|…" records (one per process) plus "Y|…" (system)
# and "N|now" (a clock in centiseconds) on stdout; PR_AWK_MAIN then turns CPU
# time into CPU % against the previous snapshot (a file in STATE_DIR), groups
# apps and emits sort keys, and one sort orders the keys. Raw record:
#   R|pid|ppid|user|cputime_cs|pct10(-1 = from deltas)|rss_kb|elapsed_s|state|
#     nice|threads|kernel(0/1)|name|args            ('|' in values -> '!')
#   Y|ncpu|mem_kb|avail_kb|swap_kb|swapfree_kb|load|uptime_s|cpu_idle|cpu_total

# Linux: user and args from ps; everything else from /proc/<pid>/stat.
PR_AWK_LINUX='
function clean(s) { gsub(/\|/, "!", s); gsub(/\t/, " ", s); return s }
/^#PS$/ { sec = "ps"; next }
/^#SYS$/ { sec = "sys"; next }
/^#ST$/ { sec = "st"; next }
/^#PSI$/ { sec = "psi"; next }
/^#EX$/ { sec = "ex"; next }
/^#FD$/ { sec = "fd"; next }
function pv(s) { sub(/.*=/, "", s); return int(s * 10 + 0.5) }
sec == "psi" { # cpu some avg10=0.00 avg60=0.00 avg300=0.00 total=0
	if ($2 == "some") ps[$1] = pv($3) "|" pv($4) "|" pv($5)
	else if ($2 == "full") pf[$1] = pv($4) "|" pv($5)
	next
}
sec == "ex" { # /proc/PID/FILE:line
	split($0, q, "/"); pid = q[3]; w = q[4]; sub(/:.*/, "", w)
	l = $0; sub(/^[^:]*:/, "", l); nq = split(l, q, /[ \t]+/)
	hx[pid] = 1
	if (q[1] == "VmSwap:") sw[pid] = q[2]
	else if (q[1] == "Cpus_allowed_list:") cp[pid] = q[2]
	else if (q[1] == "read_bytes:") rb[pid] = q[2]
	else if (q[1] == "write_bytes:") wb[pid] = q[2]
	else if (w == "limits" && q[4] ~ /^[0-9]+$/) lim[pid] = q[4]
	next
}
sec == "fd" {
	if ($0 ~ /^\/proc\/[0-9]+\/fd:$/) { split($0, q, "/"); fp = q[3] }
	else if ($0 ~ /^[0-9]+$/) fd[fp]++
	next
}
sec == "ps" {
	if ($1 !~ /^[0-9]+$/) next
	u[$1] = $2
	a = $0
	sub(/^[ \t]*[0-9]+[ \t]+[^ \t]+[ \t]*/, "", a)
	ar[$1] = a
	next
}
sec == "sys" {
	if ($1 == "MemTotal:") mt = $2
	else if ($1 == "MemAvailable:") ma = $2
	else if ($1 == "MemFree:") mf = $2
	else if ($1 == "Buffers:") mb = $2
	else if ($1 == "Cached:") mc = $2
	else if ($1 == "SwapTotal:") swt = $2
	else if ($1 == "SwapFree:") swf = $2
	else if ($1 == "cpu") { tot = 0; for (i = 2; i <= NF; i++) tot += $i; idle = $5 + $6 }
	else if ($1 ~ /^cpu[0-9]/) nc++
	else if (NF == 5 && $4 ~ /\//) la = $1 " " $2 " " $3
	else if (NF == 2 && $1 ~ /^[0-9.]+$/ && up == "") up = $1
	next
}
sec == "st" {
	n = length($0)
	for (j = n; j > 0; j--) if (substr($0, j, 1) == ")") break
	if (j == 0) next
	s = index($0, "(")
	pid = $1 + 0
	comm = substr($0, s + 1, j - s - 1)
	m = split(substr($0, j + 2), f, " ")
	if (m < 22) next
	acc = (f[12] + f[13]) * 100 / hz
	et = up - f[20] / hz
	if (et < 0) et = 0
	k = (pid == 2 || f[2] == 2) ? 1 : 0
	if (!k) kp[++nk] = pid
	usr = (pid in u) ? u[pid] : "?"
	args = (pid in ar) ? ar[pid] : ""
	if (args == "") args = "[" comm "]"
	printf "R|%d|%d|%s|%.0f|-1|%.0f|%.0f|%s|%s|%s|%d|%s|%s\n", pid, f[2], clean(usr), acc, f[22] * pg, et, f[1], f[17], f[18], k, clean(comm), clean(args)
}
END {
	if (ma == "") ma = mf + mb + mc
	printf "Y|%d|%.0f|%.0f|%.0f|%.0f|%s|%.0f|%.0f|%.0f\n", nc, mt, ma, swt, swf, la, up, idle, tot
	printf "N|%.0f\n", up * 100
	for (w in ps) printf "Z|%s|%s|%s\n", w, ps[w], (w in pf) ? pf[w] : "|"
	for (i = 1; i <= nk; i++) {
		pid = kp[i]
		if (pid in hx) printf "X|%d|%s|%s|%s|%s|%s|%s\n", pid, sw[pid], fd[pid], lim[pid], rb[pid], wb[pid], cp[pid]
	}
}'

# macOS / BSD: ps gives %cpu itself (a decaying average, like top).
PR_AWK_BSD='
function clean(s) { gsub(/\|/, "!", s); gsub(/\t/, " ", s); return s }
function secs(e,   d, n, p) {
	d = 0
	if (index(e, "-")) { d = substr(e, 1, index(e, "-") - 1); e = substr(e, index(e, "-") + 1) }
	n = split(e, p, ":")
	if (n == 3) return d * 86400 + p[1] * 3600 + p[2] * 60 + p[3]
	if (n == 2) return d * 86400 + p[1] * 60 + p[2]
	return d * 86400 + e
}
function kb(x,   v) {
	v = x + 0
	if (x ~ /G$/) return v * 1048576
	if (x ~ /M$/) return v * 1024
	if (x ~ /K$/) return v
	return v / 1024
}
/^#[A-Z]+$/ { sec = substr($0, 2); next }
sec == "PS" {
	if ($1 !~ /^[0-9]+$/) next
	n++
	pid[n] = $1; pp[n] = $2; us[n] = $3; pc[n] = $4; rs[n] = $5
	et[n] = secs($6); ac[n] = int(secs($7) * 100 + 0.5); st[n] = substr($8, 1, 1); ni[n] = $9
	c = $0
	for (i = 1; i <= 9; i++) sub(/^[ \t]*[^ \t]+/, "", c)
	sub(/^[ \t]+/, "", c)
	cm[n] = c
	next
}
sec == "ARGS" { if ($1 !~ /^[0-9]+$/) next; a = $0; sub(/^[ \t]*[0-9]+[ \t]*/, "", a); ar[$1] = a; next }
sec == "NCPU" { nc = $1; next }
sec == "MEM" { mt = $1 / 1024; next }
sec == "LOAD" { la = $2 " " $3 " " $4; next }
sec == "SWAP" { swt = kb($3); swf = kb($9); next }
sec == "BOOT" { b = $0; sub(/^[^=]*= */, "", b); sub(/,.*/, "", b); boot = b + 0; next }
sec == "VM" {
	if ($0 ~ /page size of/) { p = $0; sub(/^.*page size of /, "", p); pgs = p + 0 }
	else if ($1 == "Pages" && ($2 == "free:" || $2 == "inactive:" || $2 == "speculative:")) { v = $3; sub(/\.$/, "", v); fr += v }
	next
}
sec == "NOW" { now = $1; next }
END {
	if (pgs == 0) pgs = 4096
	for (i = 1; i <= n; i++) {
		a = (pid[i] in ar) ? ar[pid[i]] : cm[i]
		printf "R|%d|%d|%s|%.0f|%d|%.0f|%.0f|%s|%s|-|0|%s|%s\n", pid[i], pp[i], clean(us[i]), ac[i], int(pc[i] * 10 + 0.5), rs[i], et[i], st[i], ni[i], clean(cm[i]), clean(a)
	}
	up = (boot > 0 && now > boot) ? now - boot : 0
	printf "Y|%d|%.0f|%.0f|%.0f|%.0f|%s|%.0f|0|0\n", nc, mt, fr * pgs / 1024, swt, swf, la, up
	print "N|-1"
}'

# Windows: one PowerShell call (Win32_Process: parent, CPU time, working
# set, session, threads, priority, start, command line). Read on stdin by
# `powershell -Command -`, one statement per line.
PR_PS='$ErrorActionPreference="SilentlyContinue"
$os=Get-CimInstance Win32_OperatingSystem
$me=(Get-CimInstance Win32_Process -Filter "ProcessId=$PID").SessionId
"N|"+[DateTime]::UtcNow.Ticks
"Y|"+$env:NUMBER_OF_PROCESSORS+"|"+$os.TotalVisibleMemorySize+"|"+$os.FreePhysicalMemory+"|"+$os.TotalVirtualMemorySize+"|"+$os.FreeVirtualMemory+"|"+$os.LastBootUpTime.ToUniversalTime().Ticks+"|"+$me
foreach($p in Get-CimInstance Win32_Process){ $c=0; if($p.CreationDate){$c=$p.CreationDate.ToUniversalTime().Ticks}; $cl=([string]$p.CommandLine) -replace "[|`r`n`t]"," "; "W|"+$p.ProcessId+"|"+$p.ParentProcessId+"|"+([UInt64]$p.KernelModeTime+[UInt64]$p.UserModeTime)+"|"+$p.WorkingSetSize+"|"+$p.SessionId+"|"+$p.ThreadCount+"|"+$p.Priority+"|"+$c+"|"+$p.HandleCount+"|"+$p.ReadTransferCount+"|"+$p.WriteTransferCount+"|"+($p.Name -replace "\|","!")+"|"+$cl }
'

PR_AWK_WIN='
BEGIN { FS = "|" }
{ sub(/\r$/, "") }
$1 == "N" { now = $2; next }
$1 == "Y" { nc = $2; mt = $3; mf = $4; vt = $5; vf = $6; boot = $7; me = $8; next }
$1 == "W" { n++; L[n] = $0; next }
END {
	for (i = 1; i <= n; i++) {
		m = split(L[i], f, "|")
		args = f[14]
		for (j = 15; j <= m; j++) args = args "!" f[j]
		sess = f[6]
		usr = (sess == me) ? uname : ((sess == 0) ? "SYSTEM" : "session " sess)
		et = (f[9] > 0 && now > f[9]) ? (now - f[9]) / 10000000 : 0
		k = (f[2] == 0) ? 1 : 0
		comm = f[13]
		if (args == "" || args ~ /^ *$/) args = comm
		printf "R|%d|%d|%s|%.0f|-1|%.0f|%.0f|-|p%s|%s|%d|%s|%s\n", f[2], f[3], usr, f[4] / 100000, f[5] / 1024, et, f[8], f[7], k, comm, args
		if (ext && !k) printf "X|%d||%s||%s|%s|\n", f[2], f[10], f[11], f[12]
	}
	swt = vt - mt
	if (swt < 0) swt = 0
	used = (vt - vf) - (mt - mf)
	swf = swt - used
	if (swf < 0) swf = 0
	if (swf > swt) swf = swt
	up = (boot > 0 && now > boot) ? (now - boot) / 10000000 : 0
	printf "Y|%d|%.0f|%.0f|%.0f|%.0f|-|%.0f|0|0\n", nc, mt, mf, swt, swf, up
	printf "N|%.0f\n", now / 100000
}'

# Windows without PowerShell: tasklist only (no parent, no CPU).
PR_AWK_WINLITE='
BEGIN { FS = "\",\"" }
{
	sub(/\r$/, ""); sub(/^"/, ""); sub(/"$/, "")
	if (NF < 5) next
	m = $5; gsub(/[^0-9]/, "", m)
	printf "R|%d|0|%s|0|-1|%.0f|0|-|-|0|%d|%s|%s\n", $2, $3, m, ($2 == 0) ? 1 : 0, $1, $1
}
END { printf "Y|%d|0|0|0|0|-|0|0|0\n", nc; print "N|0" }'

# Common stage: CPU % from the previous snapshot, apps, sort keys, totals.
#   P|idx|pid|ppid|user|cpu10|mem10|rss|et|state|nice|threads|kernel|acc|name|args
#   A|aidx|name|count|cpu10|rss|mem10|pids|kernel
#   X|pid|swap|files|limit|read KB/s|write KB/s|read|written|cpus   (only with ext)
#   Z|cpu/memory/io|some10|some60|some300|full60|full300            (pressure)
#   K|key|sortable|idx     (c m p n t i w f for processes, ac am an ak for apps;
#                          scan_job then joins each order into K|key|i i i )
#   S|ncpu|load|mem|avail|swap|swapfree|uptime|cpu10|procs|run|zombie|stopped|threads|users
PR_AWK_MAIN='
BEGIN {
	FS = "|"
	while ((getline l < prev) > 0) {
		split(l, w, " ")
		if (w[1] == "N") pnow = w[2]
		else if (w[1] == "C") { pidle = w[2]; ptot = w[3] }
		else pacc[w[1]] = w[2]
	}
	close(prev)
	if (ext) {
		while ((getline l < prevx) > 0) {
			split(l, w, " ")
			if (w[1] == "N") xnow = w[2]; else { pr[w[1]] = w[2]; pw[w[1]] = w[3] }
		}
		close(prevx)
	}
}
function rate(v, old, has, et,   d) { # bytes -> KB/s since the last reading, else over its lifetime
	if (v == "") return ""
	d = now - xnow
	if (xnow != "" && d > 0 && has && v + 0 >= old + 0) return int((v - old) * 100 / d / 1024 + 0.5)
	return (et > 0) ? int(v / et / 1024 + 0.5) : 0
}
$1 == "X" { xa[$2] = $3 "|" $4 "|" $5; xr[$2] = $6; xw[$2] = $7; xc[$2] = $8; xs[$2] = $3; xf[$2] = $4; next }
$1 == "Z" { print; next }
$1 == "R" { n++; for (j = 2; j <= 14; j++) F[n, j] = $j; next }
$1 == "Y" { nc = $2; mt = $3; ma = $4; swt = $5; swf = $6; la = $7; up = $8; idle = $9; tot = $10; next }
$1 == "N" { now = $2; next }
END {
	dn = now - pnow
	if (nc < 1) nc = 1
	print "N " now > nprev
	if (ext) print "N " now > nprevx
	if (tot > 0) print "C " idle " " tot > nprev
	for (i = 1; i <= n; i++) {
		pid = F[i, 2]; acc = F[i, 5] + 0; pct = F[i, 6] + 0; rss = F[i, 7] + 0; et = F[i, 8] + 0; k = F[i, 12] + 0
		if (pct >= 0) c = pct
		else if (pnow != "" && dn > 0 && (pid in pacc) && acc >= pacc[pid]) c = int((acc - pacc[pid]) * 1000 / dn + 0.5)
		else if (et > 0) c = int(acc * 10 / et + 0.5)
		else c = 0
		if (c < 0) c = 0
		if (k && F[i, 13] ~ /Idle/) c = 0
		mm = (mt > 0) ? int(rss * 1000 / mt + 0.5) : 0
		print pid " " acc > nprev
		z = i - 1
		if (ext && (pid in xa)) {
			rr = rate(xr[pid], pr[pid], pid in pr, et); wr = rate(xw[pid], pw[pid], pid in pr, et)
			printf "X|%s|%s|%s|%s|%s|%s|%s\n", pid, xa[pid], rr, wr, xr[pid], xw[pid], xc[pid]
			print pid, xr[pid] + 0, xw[pid] + 0 > nprevx
			printf "K|i|%012.0f|%d\n", 999999999999 - rr - wr, z
			printf "K|w|%012.0f|%d\n", 999999999999 - xs[pid], z
			printf "K|f|%012.0f|%d\n", 999999999999 - xf[pid], z
		}
		printf "P|%d|%s|%s|%s|%d|%d|%.0f|%.0f|%s|%s|%s|%d|%.0f|%s|%s\n", z, pid, F[i, 3], F[i, 4], c, mm, rss, et, F[i, 9], F[i, 10], F[i, 11], k, acc, F[i, 13], F[i, 14]
		if (!k) {
			np++; csum += c; s = F[i, 9]
			if (s ~ /^R/) nr++
			else if (s ~ /^Z/) nz++
			else if (s ~ /^[Tt]/) ns++
			nth += F[i, 11]
			if (!(F[i, 4] in us)) { us[F[i, 4]] = 1; nu++ }
		}
		printf "K|c|%010d|%d\n", 999999999 - c, z
		printf "K|m|%015.0f|%d\n", 999999999999999 - rss, z
		printf "K|p|%010d|%d\n", pid, z
		printf "K|n|%s|%d\n", tolower(F[i, 13]), z
		printf "K|t|%015.0f|%d\n", 999999999999999 - acc, z
		nm = F[i, 13]
		if (!(nm in ai)) { na++; ai[nm] = na; an[na] = nm }
		a = ai[nm]; acnt[a]++; acpu[a] += c; arss[a] += rss; amem[a] += mm
		apid[a] = apid[a] ((apid[a] == "") ? "" : " ") pid
		if (k) akr[a] = 1
	}
	close(nprev)
	if (ext) close(nprevx)
	for (a = 1; a <= na; a++) {
		x = a - 1
		printf "A|%d|%s|%d|%d|%.0f|%d|%s|%d\n", x, an[a], acnt[a], acpu[a], arss[a], amem[a], apid[a], (a in akr) ? 1 : 0
		printf "K|ac|%010d|%d\n", 999999999 - acpu[a], x
		printf "K|am|%015.0f|%d\n", 999999999999999 - arss[a], x
		printf "K|an|%s|%d\n", tolower(an[a]), x
		printf "K|ak|%010d|%d\n", 999999999 - acnt[a], x
	}
	if (tot > 0 && ptot != "" && tot > ptot) sc = int(((tot - ptot) - (idle - pidle)) * 1000 / (tot - ptot) + 0.5)
	else sc = int(csum / nc + 0.5)
	if (sc > 1000) sc = 1000
	if (sc < 0) sc = 0
	printf "S|%d|%s|%.0f|%.0f|%.0f|%.0f|%.0f|%d|%d|%d|%d|%d|%d|%d\n", nc, la, mt, ma, swt, swf, up, sc, np, nr, nz, ns, nth, nu
}'

pr_raw_linux() { # ext(0/1)
	local hz="" pg="" a l
	[[ -r $STATE_DIR/conf ]] && read -r hz pg <"$STATE_DIR/conf"
	if [[ -z $hz || -z $pg ]]; then
		hz=$(getconf CLK_TCK 2>/dev/null)
		pg=$(getconf PAGESIZE 2>/dev/null)
		[[ $hz =~ ^[0-9]+$ ]] || hz=100
		[[ $pg =~ ^[0-9]+$ ]] || pg=4096
		pg=$((pg / 1024))
		((pg > 0)) || pg=4
		printf '%s %s\n' "$hz" "$pg" >"$STATE_DIR/conf"
	fi
	{
		echo "#PS"
		ps -ww -eo pid,user:32,args 2>/dev/null || ps -o pid,user,args 2>/dev/null
		echo "#SYS"
		cat /proc/uptime /proc/loadavg /proc/meminfo /proc/stat 2>/dev/null
		echo "#ST"
		cat /proc/[0-9]*/stat 2>/dev/null
		echo "#PSI" # Linux 4.20+; the files hold two short lines each
		for a in cpu memory io; do
			while read -r l; do printf '%s %s\n' "$a" "$l"; done <"/proc/pressure/$a"
		done 2>/dev/null
		if (($1)); then
			echo "#EX"
			grep -sHE '^(VmSwap|Cpus_allowed_list|read_bytes|write_bytes|Max open files)' /proc/[0-9]*/status /proc/[0-9]*/io /proc/[0-9]*/limits 2>/dev/null
			echo "#FD"
			ls /proc/[0-9]*/fd 2>/dev/null
		fi
	} | awk -v hz="$hz" -v pg="$pg" "$PR_AWK_LINUX"
}

pr_raw_bsd() {
	{
		echo "#PS"
		ps -axo pid=,ppid=,user=,%cpu=,rss=,etime=,time=,state=,nice=,ucomm=
		echo "#ARGS"
		ps -axww -o pid=,args=
		echo "#NCPU"
		sysctl -n hw.ncpu
		echo "#MEM"
		sysctl -n hw.memsize
		echo "#LOAD"
		sysctl -n vm.loadavg
		echo "#SWAP"
		sysctl -n vm.swapusage
		echo "#BOOT"
		sysctl -n kern.boottime
		echo "#VM"
		vm_stat
		echo "#NOW"
		date +%s
	} 2>/dev/null | awk "$PR_AWK_BSD"
}

pr_raw_win() {
	printf '%s\n' "$PR_PS" | wcmd powershell.exe -NoProfile -NonInteractive -Command - 2>/dev/null |
		awk -v uname="$ME" -v ext="$1" "$PR_AWK_WIN"
}

pr_raw_winlite() {
	wcmd tasklist.exe /FO CSV /NH 2>/dev/null | awk -v nc="${NUMBER_OF_PROCESSORS:-1}" "$PR_AWK_WINLITE"
}

# Extras on a full scan: ports (lib/ports.sh), systemd unit / container
# (Linux cgroups), Windows services (tasklist /SVC), container names.
#   Q|pid|ports   U|pid|unit|container   D|id12|name
pr_extras() {
	local ids="" line
	if [[ -n ${_PT_LIB_LOADED:-} ]] && pt_detect; then
		pt_collect 2>/dev/null | awk -F'|' '$1 == "L" && $6 != "" {
			k = $6; p = $5 "/" $2
			if (!((k SUBSEP p) in s)) { s[k SUBSEP p] = 1; q[k] = q[k] ((q[k] == "") ? "" : " ") p }
		}
		END { for (k in q) printf "Q|%s|%s\n", k, q[k] }'
	fi
	case $BK in
	linux)
		ids=$(grep -H '' /proc/[0-9]*/cgroup 2>/dev/null | awk -F: '{
			split($1, p, "/"); pid = p[3]
			path = $0; sub(/^[^:]*:[^:]*:[^:]*:/, "", path)
			unit = ""; ctr = ""
			n = split(path, s, "/")
			for (i = n; i >= 1; i--) if (s[i] ~ /\.service$/ && unit == "") unit = s[i]
			if (match(path, /docker[-\/][0-9a-f]+/)) ctr = substr(path, RSTART + 7, 12)
			else if (match(path, /libpod-[0-9a-f]+/)) ctr = substr(path, RSTART + 7, 12)
			else if (path ~ /kubepods/) ctr = "k8s"
			if ((unit != "" || ctr != "") && !(pid in seen)) { seen[pid] = 1; printf "U|%s|%s|%s\n", pid, unit, ctr }
		}')
		[[ -n $ids ]] && printf '%s\n' "$ids"
		if [[ $ids == *"|"[0-9a-f][0-9a-f][0-9a-f][0-9a-f]* ]] && command -v docker >/dev/null 2>&1; then
			pr_dk_names
		fi
		;;
	win | winlite)
		wcmd tasklist.exe /SVC /FO CSV /NH 2>/dev/null | awk -F'","' '{
			sub(/\r$/, ""); sub(/^"/, ""); sub(/"$/, "")
			if (NF >= 3 && $3 != "N/A") { gsub(/\|/, "!", $3); printf "U|%s|%s|\n", $2, $3 }
		}'
		;;
	esac
}

# The kernel writes one line per victim; the cgroup stands in a line before it.
#   4.19+   oom-kill:constraint=…,oom_memcg=/a,task_memcg=/a/b,task=x,pid=1,uid=0
#   before  Task in /a/b killed as a result of limit of /a
#   both    [Memory cgroup out|Out] of memory: Killed process 1 (x) total-vm:…
# -> O|time|pid|name|KB|cgroup|group or machine|limiting cgroup, newest first
PR_AWK_OOM='
function clean(s) { gsub(/\|/, "!", s); gsub(/[\001-\037\177]/, "?", s); return s }
function kb(s, k) { if (match(s, k ":[0-9]+")) return substr(s, RSTART + length(k) + 1, RLENGTH - length(k) - 1) + 0; return 0 }
function val(s, k,   p) { p = index(s, "," k "="); if (!p) return ""; s = substr(s, p + length(k) + 2); sub(/,.*/, "", s); return s }
{ sub(/\r$/, ""); sub(/^<[0-9]+>/, "") }
/oom-kill:constraint=/ { cg = val($0, "task_memcg"); lm = val($0, "oom_memcg"); grp = ""; next }
/Task in .* killed as a result of limit of/ {
	cg = $0; sub(/^.*Task in /, "", cg); lm = cg
	sub(/ killed as a result of limit of.*/, "", cg); sub(/^.* killed as a result of limit of /, "", lm); next
}
/Tasks in .* are going to be killed due to memory.oom.group/ {
	grp = $0; sub(/^.*Tasks in /, "", grp); sub(/ are going to be killed due to.*/, "", grp); next
}
match($0, /Killed process [0-9]+ \(/) {
	pid = substr($0, RSTART + 15, RLENGTH - 17)
	r = substr($0, RSTART + RLENGTH); pre = substr($0, 1, RSTART - 1)
	if (!match(r, /\),? (UID |total-vm:)/)) next
	nm = substr(r, 1, RSTART - 1); r = substr(r, RSTART)
	if ($0 ~ /^\[/) { t = $0; sub(/^\[ */, "", t); t = now - up + t } else t = $1
	if (cg == "") cg = grp
	sc = (pre ~ /Memory cgroup/ || lm != "") ? "group" : "machine"
	o[++n] = sprintf("O|%.0f|%s|%s|%.0f|%s|%s|%s", t, pid, clean(nm), kb(r, "anon-rss") + kb(r, "file-rss") + kb(r, "shmem-rss"), clean(cg), sc, clean(lm))
	cg = lm = ""
}
END { for (i = n; i > 0 && i > n - 500; i--) print o[i] }'

PR_OOM_GREP='oom-kill:|Killed process|killed as a result of limit|memory\.oom\.group'
pr_klog() { # source [all|wrapper…] : kernel log lines that may tell of a kill ("all": every line)
	local src=$1 all=0
	local -a c=(journalctl -q --no-pager -o short-unix --since "30 days ago" _TRANSPORT=kernel)
	shift
	[[ ${1:-} == all ]] && all=1 && shift
	if [[ $src == dmesg ]]; then
		"$@" dmesg
		return
	fi
	# Searching in journalctl is many times faster, where it was built in.
	((all)) || [[ $(journalctl --version 2>/dev/null) != *+PCRE2* ]] || c+=(-g "$PR_OOM_GREP")
	ut_tmo 20 "$@" "${c[@]}"
}

pr_oom() { # [wrapper…] -> o|source, then the O records; nothing when nothing happened since the last time
	local k v n="" up=0 src="" old=""
	while read -r k v; do [[ $k == oom_kill ]] && n=$v; done </proc/vmstat
	[[ -r $STATE_DIR/oom ]] && read -r old <"$STATE_DIR/oom"
	[[ -n $n && $old == "$n:$*" ]] && return 0
	read -r up _ </proc/uptime
	ut_now
	if command -v journalctl >/dev/null 2>&1 &&
		[[ -n $(ut_tmo 5 "$@" journalctl -q --no-pager -n 1 -o cat _TRANSPORT=kernel 2>/dev/null) ]]; then
		src=journal
	elif "$@" dmesg >/dev/null 2>&1; then
		src=dmesg
	elif command -v dmesg >/dev/null 2>&1; then
		src=denied
	else src=none; fi
	printf 'o|%s\n' "$src"
	case $src in journal | dmesg) pr_klog "$src" "$@" 2>/dev/null | awk -v now="$UT_AT" -v up="$up" "$PR_AWK_OOM" ;; esac
	printf '%s\n' "$n:$*" >"$STATE_DIR/oom"
}

# Core dumps: the places the systems use, and where core_pattern points.
pr_core_pat() { CPAT="" && { read -r CPAT </proc/sys/kernel/core_pattern; } 2>/dev/null; }

pr_core_glob() { # absolute core_pattern -> CGLOB, CRE (regex), CRN / CRP (its groups for name and pid) ; 1 = cannot be listed
	local s=$1 i c n=0
	CGLOB="" CRE="^" CRN=0 CRP=0
	[[ ${s%/*} == *%* || $s == *[][*?\\]* ]] && return 1
	for ((i = 0; i < ${#s}; i++)); do
		c=${s:i:1}
		if [[ $c == % ]]; then
			i=$((i + 1))
			c=${s:i:1}
			if [[ $c != % ]]; then
				CGLOB+="*"
				n=$((n + 1))
				case $c in
				e | f | E | h) CRE+="(.+)" ;;
				*) CRE+="([0-9]+)" ;;
				esac
				case $c in e | E) CRN=$n ;; p | P) CRP=$n ;; esac
				continue
			fi
		fi
		CGLOB+=$c
		case $c in [A-Za-z0-9/_-]) CRE+=$c ;; *) CRE+="\\$c" ;; esac
	done
	((CRP)) || { CRE+="(\\.([0-9]+))?" && CRP=$((n + 2)); } # core_uses_pid
	CRE+='$'
}

PR_AWK_CORE='
BEGIN { FS = "|" }
$1 == "p" { nm[$4] = $2; pd[$4] = $3; next }
{
	p = $5; for (i = 6; i <= NF; i++) p = p "|" $i
	if (p in seen || NF < 5) next
	seen[p] = 1
	b = p; sub(/.*\//, "", b); n = ""; pid = ""
	if (p in nm) { n = nm[p]; pid = pd[p]; gsub(/!/, "/", n) }
	else if (p ~ /\/systemd\/coredump\//) { # core.NAME.UID.BOOT.PID.TIME[.zst]
		k = split(b, f, ".")
		for (i = 4; i < k; i++) if (length(f[i]) == 32) { pid = f[i + 1]; for (j = 2; j < i - 1; j++) n = n (n == "" ? "" : ".") f[j]; break }
		gsub(/\\x2f/, "/", n); gsub(/\\x20/, " ", n); gsub(/\\x2d/, "-", n)
	} else if (b ~ /\.crash$/) { n = b; sub(/\.[0-9]+\.crash$/, "", n); gsub(/_/, "/", n) } # apport
	else if (b == "coredump") { k = split(p, f, "/"); n = f[k - 1]; pid = n; sub(/.*-/, "", pid) } # abrt
	else if (b ~ /\.[0-9]+\.dmp$/) { n = b; sub(/\.[0-9]+\.dmp$/, "", n); pid = b; sub(/\.dmp$/, "", pid); sub(/.*\./, "", pid) }
	else if (b ~ /^core\.[0-9]+$/) { pid = substr(b, 6) }
	if (n == "") n = b
	gsub(/\|/, "!", n)
	printf "C|%s|%s|%s|%s|%s|%s|%s\n", $2, $1, $3, $4, pid, n, p
}'

pr_cores() { # -> c|where|note, then C|time|bytes|mode|uid|pid|program|path, newest first
	local p w="" note="" la=${LOCALAPPDATA:-} sr=${SYSTEMROOT:-} IFS=""
	local -a fl=() more=()
	CPAT="" CGLOB=""
	case $BK in
	linux)
		pr_core_pat
		more=(/var/lib/systemd/coredump/core.* /var/crash/*.crash /var/lib/apport/coredump/core.* /var/spool/abrt/*/coredump)
		case $CPAT in
		"|"*systemd-coredump*) w="systemd-coredump" note="kept in /var/lib/systemd/coredump, old ones are removed by systemd" ;;
		"|"*) w="a program" note="the kernel hands them to: ${CPAT#|}" ;;
		/*)
			w="${CPAT%/*}" note="core_pattern is $CPAT"
			# shellcheck disable=SC2206 # a glob on purpose; IFS is empty, so spaces stay
			if pr_core_glob "$CPAT"; then more+=($CGLOB $CGLOB.[0-9]*); else note+=" (the folder changes, so they are not listed)"; fi
			;;
		"") w="nowhere" note="core_pattern is empty" ;;
		*) w="program folder" note="each lands in the folder its program ran in, as $CPAT, so they are not listed here" ;;
		esac
		;;
	bsd) more=(/cores/core.*) w="/cores" note="only when the limit for core files is raised (ulimit -c)" ;;
	*)
		la=${la//\\//} sr=${sr//\\//}
		more=("$la"/CrashDumps/*.dmp "$sr"/Minidump/*.dmp "$sr"/MEMORY.DMP)
		w="CrashDumps" note="Windows Error Reporting keeps them when LocalDumps is switched on; blue screens in Minidump"
		;;
	esac
	printf 'c|%s|%s\n' "${w//|/!}" "${note//|/!}"
	for p in ${more[@]+"${more[@]}"}; do
		[[ -f $p && ! -L $p && $p != *[[:cntrl:]]* ]] && fl+=("$p")
	done
	((${#fl[@]})) || return 0
	{
		if [[ -n $CGLOB ]]; then
			for p in "${fl[@]}"; do
				[[ $p =~ $CRE ]] || continue
				((CRN)) && w=${BASH_REMATCH[CRN]} || w=""
				printf 'p|%s|%s|%s\n' "${w//|/!}" "${BASH_REMATCH[CRP]:-}" "$p"
			done
		fi
		if stat -c %Y / >/dev/null 2>&1; then w=-c note='%s|%Y|%a|%u|%n'; else w=-f note='%z|%m|%Lp|%u|%N'; fi
		printf '%s\0' "${fl[@]}" | xargs -0 stat "$w" "$note" 2>/dev/null
	} | awk "$PR_AWK_CORE" | LC_ALL=C sort -t'|' -k2,2nr | head -n 500
}

# cgroups, v2 (one tree) and v1 (a tree per controller).
#   g|version|root   G|path|KB|limit KB|peak KB|kills|cpu10|quota10|tasks
PR_AWK_CG='
BEGIN {
	while ((getline l < prev) > 0) { k = index(l, " "); if (pnow == "") pnow = substr(l, 1, k - 1); else pu[substr(l, k + 1)] = substr(l, 1, k - 1) }
	close(prev)
}
function kb(v) { return (v ~ /^[0-9]+$/ && v + 0 < 9000000000000000000) ? sprintf("%.0f", v / 1024) : "" }
{
	k = index($0, ":"); f = substr($0, 1, k - 1); v = substr($0, k + 1)
	if (k == 0) next
	f = substr(f, length(root) + 1)
	if (ver == 1) sub(/^\/[^\/]*/, "", f) # the controller
	b = f; sub(/.*\//, "", b); sub(/\/[^\/]*$/, "", f)
	if (f == "") f = "/"
	split(v, w, " "); s[f] = 1
	if (b == "memory.current" || b == "memory.usage_in_bytes") m[f] = kb(v)
	else if (b == "memory.max" || b == "memory.limit_in_bytes") { if (v + 0 < 9000000000000000000) mx[f] = kb(v) }
	else if (b == "memory.peak" || b == "memory.max_usage_in_bytes") pk[f] = kb(v)
	else if (b == "memory.events" || b == "memory.oom_control") { if (w[1] == "oom_kill") ok[f] = w[2] }
	else if (b == "cpu.stat") { if (w[1] == "usage_usec") u[f] = w[2] }
	else if (b == "cpuacct.usage") u[f] = v / 1000
	else if (b == "cpu.max") { if (w[1] != "max" && w[2] > 0) q[f] = int(w[1] * 1000 / w[2] + 0.5) }
	else if (b == "cpu.cfs_quota_us") qu[f] = v
	else if (b == "cpu.cfs_period_us") qp[f] = v
	else if (b == "pids.current") p[f] = v
}
END {
	print now " now" > nprev
	for (f in s) {
		c = ""
		if (f in u) {
			printf "%.0f %s\n", u[f], f > nprev
			if (pnow != "" && now > pnow && (f in pu) && u[f] >= pu[f]) c = int((u[f] - pu[f]) / (now - pnow) / 10 + 0.5)
		}
		if (qu[f] > 0 && qp[f] > 0) q[f] = int(qu[f] * 1000 / qp[f] + 0.5)
		if (m[f] + 0 == 0 && p[f] + 0 == 0 && ok[f] + 0 == 0) continue
		n = f; gsub(/\|/, "!", n)
		printf "G|%s|%s|%s|%s|%s|%s|%s|%s\n", n, m[f], mx[f], pk[f], ok[f], c, q[f], p[f]
	}
	close(nprev)
}'

pr_cgroups() {
	local root=${PROC_CGROUP:-/sys/fs/cgroup} ver=2 up=0
	local -a d
	if [[ -r $root/cgroup.controllers ]]; then
		d=("$root")
	elif [[ -d $root/memory ]]; then
		ver=1
		d=("$root/memory" "$root/pids")
		if [[ -d $root/cpuacct ]]; then d+=("$root/cpuacct"); fi
		[[ $root/cpu -ef $root/cpuacct ]] || d+=("$root/cpu")
	else
		printf 'g|0|\n'
		return 0
	fi
	printf 'g|%s|%s\n' "$ver" "$root"
	read -r up _ </proc/uptime
	[[ -e $STATE_DIR/prevg ]] || : >"$STATE_DIR/prevg"
	# The trailing slash follows the links that v1 uses for its controllers.
	find "${d[@]/%//}" -type f \( -name memory.current -o -name memory.max -o -name memory.peak -o -name memory.events \
		-o -name cpu.stat -o -name cpu.max -o -name pids.current -o -name memory.usage_in_bytes \
		-o -name memory.limit_in_bytes -o -name memory.max_usage_in_bytes -o -name memory.oom_control \
		-o -name cpuacct.usage -o -name cpu.cfs_quota_us -o -name cpu.cfs_period_us \) \
		-exec grep -sH '' {} + 2>/dev/null | sed 's,//*,/,' |
		awk -v root="$root" -v ver="$ver" -v now="${up/./}" -v prev="$STATE_DIR/prevg" -v nprev="$STATE_DIR/prevg.new" "$PR_AWK_CG" |
		LC_ALL=C sort -t'|' -k3,3nr
	[[ -s $STATE_DIR/prevg.new ]] && mv -f -- "$STATE_DIR/prevg.new" "$STATE_DIR/prevg" 2>/dev/null
	return 0
}

pr_sched_job() { # -> w|on / off / na|cron minutes|channel
	local l e="" c=""
	declare -F sc_state >/dev/null || return 0
	sc_state "$PR_TAG"
	if [[ $SC_ST == on && $SC_BE == crontab ]]; then
		while IFS= read -r l; do
			sc_tagged "$l" "$PR_TAG" || continue
			e=${l%% *} e=${e#\*/}
			[[ $e == "*" ]] && e=1
			c=${l##*"'--notify' '"}
			c=${c%%"'"*}
		done <<<"$(crontab -l 2>/dev/null)"
	fi
	printf 'w|%s|%s|%s\n' "$SC_ST" "$e" "$c"
}

pr_dk_names() { # D|id12|name from docker ps, given up after 5 s
	local tf="$STATE_DIR/dk" p w
	: >"$tf"
	MSYS_NO_PATHCONV=1 docker ps --no-trunc --format '{{.ID}}|{{.Names}}' >"$tf" 2>/dev/null &
	p=$!
	(
		sleep 5
		kill "$p" 2>/dev/null
	) &
	w=$!
	wait "$p" 2>/dev/null
	kill "$w" 2>/dev/null
	while IFS='|' read -r p w; do
		[[ -n $p ]] && printf 'D|%s|%s\n' "${p:0:12}" "$w"
	done <"$tf"
}

scan_job() { # [full|quick] [flags] -> F, P/A/K/S, then Q/U/D/O/C on a full scan
	# flags (pr_flags): x swap, files, i/o · g cgroups · s the schedule · r kernel log as root
	prog_total 2
	local mode=${1:-quick} fl=${2:-} prev nprev ext=0
	[[ $fl == *x* ]] && ext=1
	printf 'F|%s\n' "$mode"
	((ext)) && printf 'F|ext\n'
	ut_now
	printf 'F|now|%s\n' "$UT_AT"
	pr_state_dir || {
		printf 'E|cannot make a temp folder\n'
		return 0
	}
	prev="$STATE_DIR/prev"
	nprev="$STATE_DIR/prev.new"
	[[ -e $prev ]] || : >"$prev"
	[[ -e $prev.x ]] || : >"$prev.x"
	prog_step
	case $BK in
	linux) pr_raw_linux "$ext" ;;
	bsd) pr_raw_bsd ;;
	win) pr_raw_win "$ext" ;;
	winlite) pr_raw_winlite ;;
	*)
		printf 'E|%s\n' "${BK_NOTE:-no process table}"
		return 0
		;;
	esac | awk -v prev="$prev" -v nprev="$nprev" -v ext="$ext" -v prevx="$prev.x" -v nprevx="$nprev.x" "$PR_AWK_MAIN" | LC_ALL=C sort -t'|' -k1,1 -k2,2 -k3,3 -k4,4n |
		awk -F'|' '# one K|key|i i i line per order: the UI reads lines, not thousands of them
			$1 == "K" { if ($2 != k) { if (k != "") print s; k = $2; s = "K|" k "|" } s = s $NF " "; next }
			k != "" { print s; k = "" }
			{ print }
			END { if (k != "") print s }'
	[[ -s $nprev ]] && mv -f -- "$nprev" "$prev" 2>/dev/null
	[[ -s $nprev.x ]] && mv -f -- "$nprev.x" "$prev.x" 2>/dev/null
	if [[ $mode == full ]]; then
		pr_extras
		pr_cores
		if [[ $BK == linux ]]; then if [[ $fl == *r* ]]; then pr_oom sudo -n; else pr_oom; fi; fi
	fi
	[[ $fl == *g* && $BK == linux ]] && pr_cgroups
	[[ $fl == *s* ]] && pr_sched_job
	prog_step
	return 0
}

# --- Applying a scan (fork-free) ----------------------------------------------
pr_hist_push() { # var value : append to a sparkline history (HIST_N kept)
	local hv=$1 nv="_HN${1#_H}" cur n
	cur=${!hv:-}
	n=${!nv:-0}
	if ((n >= HIST_N)); then
		cur=${cur#* }
	else
		n=$((n + 1))
	fi
	if [[ -n $cur ]]; then cur+=" $2"; else cur=$2; fi
	printf -v "$hv" '%s' "$cur"
	printf -v "$nv" '%s' "$n"
}

scan_apply() { # text: scan_job output
	# Split instead of a `read` per line: ten times faster on Windows (a live
	# refresh must not stall the keys).
	local a got=0 x v old full=0 newh=" " glob=1
	local -a ln f
	[[ $- == *f* ]] && glob=0
	set -f
	local IFS=$' \t\n'
	# shellcheck disable=SC2086
	[[ -n $VARS ]] && unset $VARS
	VARS=""
	X_PID=() X_PPID=() X_USER=() X_CPU=() X_MEM=() X_RSS=() X_ET=() X_ST=()
	X_NICE=() X_THR=() X_K=() X_ACC=() X_COMM=() X_ARGS=()
	A_NAME=() A_N=() A_CPU=() A_RSS=() A_MEM=() A_PIDS=() A_K=()
	IFS=$'\n'
	ln=($1)
	ORD_c="" ORD_m="" ORD_p="" ORD_n="" ORD_t="" ORD_i="" ORD_w="" ORD_f="" ORD_ac="" ORD_am="" ORD_an="" ORD_ak=""
	PSI_cpu="" PSI_memory="" PSI_io=""
	IFS='|'
	for x in ${ln[@]+"${ln[@]}"}; do
		f=($x)
		a=${f[1]:-}
		case ${f[0]} in
		P)
			X_PID[a]=${f[2]} X_PPID[a]=${f[3]} X_USER[a]=${f[4]} X_CPU[a]=${f[5]} X_MEM[a]=${f[6]} X_RSS[a]=${f[7]}
			X_ET[a]=${f[8]} X_ST[a]=${f[9]} X_NICE[a]=${f[10]} X_THR[a]=${f[11]} X_K[a]=${f[12]} X_ACC[a]=${f[13]}
			X_COMM[a]=${f[14]:-} X_ARGS[a]="${f[*]:15}" # the command line may hold "|" itself
			printf -v "_PX_${f[2]}" '%s' "$a"
			VARS+=" _PX_${f[2]}"
			got=1
			;;
		A)
			A_NAME[a]=${f[2]} A_N[a]=${f[3]} A_CPU[a]=${f[4]} A_RSS[a]=${f[5]} A_MEM[a]=${f[6]} A_PIDS[a]=${f[7]:-} A_K[a]=${f[8]:-}
			;;
		K) case $a in c | m | p | n | t | i | w | f | ac | am | an | ak) printf -v "ORD_$a" '%s' "${f[2]:-}" ;; esac ;;
		S)
			SY_NCPU=$a SY_LOAD=${f[2]:-} SY_MT=${f[3]:-} SY_MA=${f[4]:-} SY_ST=${f[5]:-} SY_SF=${f[6]:-} SY_UP=${f[7]:-} SY_CPU=${f[8]:-}
			SY_NP=${f[9]:-} SY_NR=${f[10]:-} SY_NZ=${f[11]:-} SY_NS=${f[12]:-} SY_NT=${f[13]:-} SY_NU=${f[14]:-}
			;;
		X)
			[[ $a =~ ^[0-9]+$ ]] || continue
			v="_XT_$a"
			printf -v "$v" '%s' "${f[*]:2}"
			XTVARS+=" $v"
			if [[ -n ${f[3]:-} && -n ${f[4]:-} ]] && ((f[4] > 0 && f[3] * 100 / f[4] >= 80)); then
				printf -v "_XF_$a" '%s' $((f[3] * 100 / f[4]))
				XTVARS+=" _XF_$a"
			fi
			;;
		Z) case $a in cpu | memory | io) printf -v "PSI_$a" '%s' "${f[*]:2}" ;; esac ;;
		g)
			G_PATH=() G_MEM=() G_MAX=() G_PEAK=() G_OOM=() G_CPU=() G_QUO=() G_PIDS=()
			G_LOADED=1 G_VER=$a G_ROOT=${f[2]:-}
			;;
		G)
			G_PATH+=("$a") G_MEM+=("${f[2]:-}") G_MAX+=("${f[3]:-}") G_PEAK+=("${f[4]:-}")
			G_OOM+=("${f[5]:-}") G_CPU+=("${f[6]:-}") G_QUO+=("${f[7]:-}") G_PIDS+=("${f[8]:-}")
			;;
		o)
			O_SRC=$a O_T=() O_PID=() O_NM=() O_KB=() O_CG=() O_SC=() O_LIM=()
			IFS=$' \t\n'
			# shellcheck disable=SC2086
			[[ -n $OVARS ]] && unset $OVARS
			OVARS=""
			IFS='|'
			;;
		O)
			O_T+=("$a") O_PID+=("${f[2]:-}") O_NM+=("${f[3]:-}") O_KB+=("${f[4]:-0}")
			O_CG+=("${f[5]:-}") O_SC+=("${f[6]:-}") O_LIM+=("${f[7]:-}")
			pr_safe "${f[3]:-}"
			v="_ON_$SK"
			[[ -n ${!v:-} ]] || OVARS+=" $v"
			printf -v "$v" '%s' $((${!v:-0} + 1))
			;;
		c) CO_WHERE=$a CO_NOTE=${f[2]:-} CO_T=() CO_SZ=() CO_MODE=() CO_UID=() CO_PID=() CO_NM=() CO_F=() ;;
		C)
			CO_T+=("$a") CO_SZ+=("${f[2]:-0}") CO_MODE+=("${f[3]:-}") CO_UID+=("${f[4]:-}") CO_PID+=("${f[5]:-}")
			CO_NM+=("${f[6]:-}") CO_F+=("${f[*]:7}")
			;;
		w) RU_SCHED=$a RU_EVERY=${f[2]:-} RU_CH=${f[3]:-} ;;
		F)
			if [[ $a == now ]]; then
				SY_NOW=${f[2]:-0}
			elif [[ $a == ext ]]; then
				IFS=$' \t\n'
				# shellcheck disable=SC2086
				[[ -n $XTVARS ]] && unset $XTVARS
				XTVARS=""
				IFS='|'
			elif [[ $a == full ]]; then
				full=1
				IFS=$' \t\n'
				# shellcheck disable=SC2086
				[[ -n $XVARS ]] && unset $XVARS
				XVARS=""
				IFS='|'
			fi
			;;
		Q | U | D)
			((full)) || continue
			case ${f[0]} in
			Q) v="_PQ_$a" ;;
			U) v="_PU_$a" ;;
			*) v="_PD_$a" ;;
			esac
			[[ $v =~ ^[A-Za-z0-9_]+$ ]] || continue
			if [[ ${f[0]} == U ]]; then printf -v "$v" '%s|%s' "${f[2]:-}" "${f[3]:-}"; else printf -v "$v" '%s' "${f[2]:-}"; fi
			XVARS+=" $v"
			;;
		E)
			BK_NOTE=$a
			got=1
			;;
		esac
	done
	IFS=$' \t\n'
	((glob)) && set +f
	((got)) || return 1
	# CPU history per process (pid) and per app, then forget the dead.
	for ((x = 0; x < ${#X_PID[@]}; x++)); do
		pr_hist_push "_H_${X_PID[x]}" $(((X_CPU[x] + 5) / 10))
		newh+="_H_${X_PID[x]} "
	done
	for ((x = 0; x < ${#A_NAME[@]}; x++)); do
		pr_safe "${A_NAME[x]}"
		pr_hist_push "_H_a_$SK" $(((A_CPU[x] + 5) / 10))
		newh+="_H_a_$SK "
	done
	for old in $HVARS; do
		# A pid's entry is looked up directly; only app names need the search.
		v="_PX_${old#_H_}"
		[[ $old == _H_[0-9]* && -n ${!v:-} ]] && continue
		[[ $newh == *" $old "* ]] && continue
		unset "$old" "_HN${old#_H}"
	done
	HVARS=$newh
	pr_hist_push H_SCPU $(((SY_CPU + 5) / 10))
	[[ -z $PSI_cpu ]] || pr_hist_push H_PCPU $(((${PSI_cpu%%|*} + 5) / 10))
	[[ -z $PSI_memory ]] || pr_hist_push H_PMEM $(((${PSI_memory%%|*} + 5) / 10))
	[[ -z $PSI_io ]] || pr_hist_push H_PIO $(((${PSI_io%%|*} + 5) / 10))
	if ((SY_MT > 0)); then pr_hist_push H_SMEM $(((SY_MT - SY_MA) * 100 / SY_MT)); fi
	# Children lists (in pid order) for the tree, the follow set and guards.
	for x in $ORD_p; do
		v="_PC_${X_PPID[x]}"
		[[ ${X_PPID[x]} == "${X_PID[x]}" || ${X_PPID[x]} == 0 ]] && continue
		if [[ -z ${!v:-} ]]; then
			printf -v "$v" '%s' "$x"
			VARS+=" $v"
		else
			printf -v "$v" '%s %s' "${!v}" "$x"
		fi
	done
	pr_follow_set
	pr_tree
	pr_rules_eval
	return 0
}
HVARS=""

pr_idx() { # pid -> PI (its index) ; 1 when not in the table
	local v="_PX_$1"
	PI=${!v:-}
	[[ -n $PI ]]
}

pr_desc() { # idx -> DESC (" i i i ", every descendant, parents first)
	local -a stack=("$1")
	local x v k
	DESC=" "
	while ((${#stack[@]})); do
		x=${stack[${#stack[@]} - 1]}
		unset "stack[${#stack[@]}-1]"
		v="_PC_${X_PID[x]}"
		for k in ${!v:-}; do
			[[ $DESC == *" $k "* ]] && continue
			DESC+="$k "
			stack+=("$k")
		done
	done
}

pr_follow_set() {
	FSET=" "
	[[ -n $FOLLOW ]] || return 0
	if ! pr_idx "$FOLLOW"; then
		FOLLOW=""
		[[ -n ${_TUI_LIB_LOADED:-} ]] && toast "the followed process has ended" "$YE"
		return 0
	fi
	pr_desc "$PI"
	FSET=" $PI${DESC}"
}

pr_tree() { # -> T_ORD / T_PFX, the visible tree (folds, kernel threads)
	T_ORD=() T_PFX=() T_NF=()
	local x p v
	local -a roots=()
	if [[ -n $FOLLOW ]] && pr_idx "$FOLLOW"; then
		roots=("$PI")
	else
		for x in $ORD_p; do
			p=${X_PPID[x]}
			v="_PX_$p"
			if [[ $p == 0 || $p == "${X_PID[x]}" || -z ${!v:-} ]]; then roots+=("$x"); fi
		done
	fi
	TV=" "
	for x in ${roots[@]+"${roots[@]}"}; do
		pr_tree_walk "$x" "" ""
	done
	# Windows reuses pids: a stale parent link can form a loop no root
	# reaches. Whatever is left is shown as its own root.
	[[ -n $FOLLOW ]] && return 0
	for x in $ORD_p; do
		[[ $TV == *" $x "* ]] && continue
		((SHOW_K == 0 && X_K[x] == 1)) && continue
		pr_tree_walk "$x" "" ""
	done
}
TV=" "

pr_tree_walk() { # idx own-prefix kids-prefix (recursive; depth stops indenting at 12)
	local i=$1 kp=$3 v k n=0 c=0 last
	[[ $TV == *" $i "* ]] && return 0
	TV+="$i "
	((SHOW_K == 0 && X_K[i] == 1)) && return 0
	T_ORD+=("$i")
	T_PFX+=("$2")
	if [[ $COLL == *" ${X_PID[i]} "* ]]; then
		pr_desc "$i"
		TV+="${DESC# }"
		for k in $DESC; do n=$((n + 1)); done
		T_NF+=("$n")
		return 0
	fi
	T_NF+=(0)
	v="_PC_${X_PID[i]}"
	for k in ${!v:-}; do n=$((n + 1)); done
	((${#kp} > 36)) && kp=${kp:0:36}
	for k in ${!v:-}; do
		c=$((c + 1))
		last=$((c == n))
		if ((last)); then
			pr_tree_walk "$k" "${kp}\`- " "${kp}   "
		else
			pr_tree_walk "$k" "${kp}|- " "${kp}|  "
		fi
	done
}

# --- Job control ----------------------------------------------------------------
pr_flags() { # full|quick -> PFL, what this scan reads beyond the process table
	PFL=""
	[[ $1 == full || $NSCAN == 1 || $SORT_T == [iwf] ]] && PFL=x
	((${SORT_C[0]:-0})) && case ${SORT_L[0]:-} in IO/S | SWAP | FILES) PFL=x ;; esac
	((SHEET == 4)) && PFL+=g
	[[ $1 == full && -z $RU_SCHED ]] && PFL+=s
	((O_ROOT)) && PFL+=r
	return 0
}

start_scan() { # [toast when finished] [full|quick]
	SCAN_DONE_MSG=${1:-}
	local mode=${2:-full} PFL
	pr_flags "$mode"
	if [[ $mode == quick ]]; then BUSY_MSG="live"; else BUSY_MSG="reading processes…"; fi
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	prog_begin
	[[ $mode == full ]] && LAST_FULL=$SECONDS
	bg_start scan_job "$mode" "$PFL" && return 0
	JOB=""
	scan_apply "$(scan_job "$mode" "$PFL")"
	prog_end
	LOADED=1
	LAST_SCAN=$SECONDS
	build_list
}

sel_key() { # -> SK2, the selection's identity (kept across rescans)
	SK2=""
	sel_gi || return 1
	case $SHEET in
	0 | 1) SK2=${X_PID[$GI]} ;;
	2) SK2=${A_NAME[$GI]} ;;
	4) SK2=${G_PATH[$GI]} ;;
	5) pr_crash_id "$GI" ;;
	*) SK2=$GI ;;
	esac
}

restore_sel() { # key : select the row with that identity again
	local k=$1 r i
	[[ -n $k ]] || return 0
	for ((r = 0; r < COUNT; r++)); do
		i=${F_IDX[$r]}
		case $SHEET in
		0 | 1) [[ ${X_PID[$i]} == "$k" ]] ;;
		2) [[ ${A_NAME[$i]} == "$k" ]] ;;
		4) [[ ${G_PATH[$i]} == "$k" ]] ;;
		5) ((i >= 0)) && pr_crash_id "$i" && [[ $SK2 == "$k" ]] ;;
		*) [[ $i == "$k" ]] ;;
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
		NSCAN=$((NSCAN + 1))
		if ((rc == 0)) && scan_apply "$(<"$BG_OUT")"; then
			build_list
			restore_sel "$k"
			[[ -n $SCAN_DONE_MSG ]] && toast "$SCAN_DONE_MSG" "$GR"
		else
			build_list
			toast "could not read the process table — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan "" quick
		;;
	esac
	return 0
}

sheet_idle() { # live refresh (lib idle tick): quick scans, a full one every 30 s
	((HELP || SETTINGS || SEARCHING)) && return 1
	[[ -z $JOB && $BK != none && $BK != pending ]] || return 1
	if ((NSCAN == 1)); then # the first CPU numbers are lifetime averages: resample soon
		((SECONDS - LAST_SCAN >= 1)) || return 1
		start_scan "" quick
		return 0
	fi
	if ((SHEET == 4 && G_LOADED == 0)) && [[ $BK == linux ]]; then
		start_scan "" quick
		return 0
	fi
	((AUTO > 0)) || return 1
	((SECONDS - LAST_SCAN >= AUTO)) || return 1
	if ((SECONDS - LAST_FULL >= 30)); then start_scan "" full; else start_scan "" quick; fi
	return 0
}

# --- Lists ------------------------------------------------------------------
pr_shown() { # idx -> 0 when the filters (kernel, mine, follow) let it through
	local i=$1
	((SHOW_K == 0 && X_K[i] == 1)) && return 1
	((MINE)) && [[ ${X_USER[i]} != "$ME" ]] && return 1
	[[ -n $FOLLOW && $FSET != *" $i "* ]] && return 1
	return 0
}

sys_row() { # row -> SR_ST (status) / SR_C (dot code)
	local p=0 l1 i n=0
	SR_ST="-" SR_C=d
	case $1 in
	0)
		pr_pct "$SY_CPU"
		SR_ST=$PCT
		p=$((SY_CPU / 10))
		;;
	1)
		((SY_MT > 0)) && p=$(((SY_MT - SY_MA) * 100 / SY_MT))
		SR_ST="${p}%"
		;;
	2)
		if ((SY_ST > 0)); then
			p=$(((SY_ST - SY_SF) * 100 / SY_ST))
			SR_ST="${p}%"
		else
			SR_ST=none
			return 0
		fi
		;;
	3)
		l1=${SY_LOAD%% *}
		if [[ -z $l1 || $l1 == - ]]; then
			SR_ST="n/a"
			return 0
		fi
		SR_ST=$l1
		pr_load100 "$l1"
		((SY_NCPU > 0)) && p=$((L100 / SY_NCPU))
		((p >= 300)) && SR_C=r && return 0
		((p >= 150)) && SR_C=y && return 0
		SR_C=g
		return 0
		;;
	4)
		pr_dur "$SY_UP"
		SR_ST=$DUR
		SR_C=g
		return 0
		;;
	5)
		SR_ST=$SY_NP
		SR_C=g
		((SY_NZ > 0)) && SR_C=y
		return 0
		;;
	8 | 9 | 10)
		pr_psi "$1" || return 0
		pr_pct "$PS60"
		SR_ST=$PCT SR_C=g
		((PS60 >= PSW)) && SR_C=y
		((PS60 >= PSC)) && SR_C=r
		return 0
		;;
	6 | 7)
		if ((${1} == 6)); then l1=$ORD_c; else l1=$ORD_m; fi
		for i in $l1; do
			((X_K[i] == 1)) && continue
			pr_short "${X_COMM[i]}"
			SR_ST=$SN
			SR_C=g
			return 0
		done
		return 0
		;;
	esac
	if ((p >= 90)); then SR_C=r; elif ((p >= 75)); then SR_C=y; else SR_C=g; fi
}

pr_load100() { # "1.25" -> L100 (125), fork-free
	local s=$1 a b
	a=${s%%.*}
	b=${s#*.}
	[[ $b == "$s" ]] && b=0
	b="${b}00"
	b=${b:0:2}
	[[ $a =~ ^[0-9]+$ ]] || a=0
	L100=$((10#$a * 100 + 10#$b))
}

SORT_KEEP=" 1 "   # the tree is an order of its own (lib/tui.sh "Sorting")
sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0 | 1) COLH=("PID NAME" CPU MEMORY MEM:6:r USER:16 IO/S:6:r SWAP:6:r FILES:6:r OOM:4:r UPTIME:8:r THREADS:7:r COMMAND:70) ;;
	2) COLH=("APP (PROCESSES)" CPU MEMORY MEM:6:r OOM:4:r PIDS:40) ;;
	3) COLH=(ITEM STATE "") ;;
	4) COLH=(GROUP MEMORY LIMIT CPU:7:r PEAK:7:r TASKS:5:r OOM:4:r PATH:70) ;;
	5) COLH=("PROGRAM (PID)" WHEN SIZE WHERE:70) ;;
	6) COLH=(PROCESS STATE NOW RULE:40 SINCE:8:r) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1
	case $SHEET in
	0 | 1)
		pr_pct "${X_MEM[i]}"
		pr_dur "${X_ET[i]}"
		ROWC=("$PCT" "${X_USER[i]}" "" "" "" "" "$DUR" "${X_THR[i]}" "${X_ARGS[i]}")
		if pr_ext "$i"; then
			if [[ -n $E_RR$E_WR ]]; then
				kb_human $((E_RR + E_WR))
				((E_RR + E_WR > 0)) && ROWC[2]=$KBH
			fi
			if ((E_SW > 0)); then
				kb_human "$E_SW"
				ROWC[3]=$KBH
			fi
			ROWC[4]=$E_FD
		fi
		pr_oom_n "${X_COMM[i]}"
		ROWC[5]=$OOMN
		;;
	2)
		pr_pct "${A_MEM[i]}"
		pr_oom_n "${A_NAME[i]}"
		ROWC=("$PCT" "$OOMN" "${A_PIDS[i]}")
		;;
	4)
		ROWC=("" "" "${G_PIDS[i]}" "${G_OOM[i]#0}" "${G_PATH[i]}")
		if [[ -n ${G_CPU[i]} ]]; then
			pr_pct "${G_CPU[i]}"
			ROWC[0]=$PCT
		fi
		if [[ -n ${G_PEAK[i]} ]]; then
			kb_human "${G_PEAK[i]}"
			ROWC[1]=$KBH
		fi
		;;
	5)
		if ((i == ROW_X || i == ROW_W)); then
			ROWC=("$CO_NOTE")
			((i == ROW_X)) && ROWC=("only root may read it here")
		elif ((i >= CO_AT)); then
			ROWC=("${CO_F[i - CO_AT]}")
		else
			pr_cgname "${O_CG[i]}"
			ROWC=("$CGN")
		fi
		;;
	6)
		ROWC=("")
		((i == ROW_X)) && return 0
		pr_rule_words "$i"
		ROWC=("$RW" "")
		if [[ -n ${RU_SINCE[i]} ]]; then
			pr_dur $((SY_NOW - RU_SINCE[i]))
			ROWC[1]=$DUR
		fi
		;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i r v nm nocase=0 hay
	CNT=(0 0 0 "" "" 0 ${#RU_KIND[@]})
	NHEAD=0
	if [[ $BK != pending && $BK != none ]]; then
		for ((i = 0; i < ${#X_PID[@]}; i++)); do pr_shown "$i" && CNT[0]=$((CNT[0] + 1)); done
		CNT[1]=${#T_ORD[@]}
		CNT[2]=${#A_NAME[@]}
		CNT[5]=$((${#O_T[@]} + ${#CO_T[@]}))
	fi
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if [[ $BK != pending && $BK != none ]]; then
		case $SHEET in
		0)
			v="ORD_$SORT_T"
			[[ -n ${!v} ]] || v=ORD_c # not read yet: the scan is on its way
			for i in ${!v}; do
				pr_shown "$i" || continue
				pr_stword "${X_ST[i]}" "$i"
				pr_short "${X_COMM[i]}"
				printf -v nm '%6s %s' "${X_PID[i]}" "$SN"
				pr_pct "${X_CPU[i]}"
				kb_human "${X_RSS[i]}"
				add_row "$i" "$nm" "$PCT" "$SC" "$KBH" "${X_PID[i]} ${X_COMM[i]} ${X_USER[i]} ${X_ARGS[i]}"
			done
			;;
		1)
			for ((r = 0; r < ${#T_ORD[@]}; r++)); do
				i=${T_ORD[r]}
				((MINE)) && [[ ${X_USER[i]} != "$ME" ]] && continue
				pr_stword "${X_ST[i]}" "$i"
				pr_short "${X_COMM[i]}"
				printf -v nm '%6s %s%s' "${X_PID[i]}" "${T_PFX[r]}" "$SN"
				((T_NF[r] > 0)) && nm+=" [+${T_NF[r]}]"
				pr_pct "${X_CPU[i]}"
				kb_human "${X_RSS[i]}"
				add_row "$i" "$nm" "$PCT" "$SC" "$KBH" "${X_PID[i]} ${X_COMM[i]} ${X_USER[i]} ${X_ARGS[i]}"
			done
			;;
		2)
			v="ORD_a$SORT_A"
			for i in ${!v}; do
				((SHOW_K == 0 && A_K[i] == 1)) && continue
				pr_short "${A_NAME[i]}"
				nm="$SN (${A_N[i]})"
				pr_pct "${A_CPU[i]}"
				hay=d
				if ((A_CPU[i] >= 800)); then hay=r; elif ((A_CPU[i] >= 250)); then hay=y; elif ((A_CPU[i] > 0)); then hay=g; fi
				kb_human "${A_RSS[i]}"
				add_row "$i" "$nm" "$PCT" "$hay" "$KBH" "${A_NAME[i]} ${A_PIDS[i]}"
			done
			;;
		3)
			for i in $V_ORD; do
				((i >= 8 && i <= 10)) && ! pr_psi "$i" && continue
				sys_row "$i"
				add_row "$i" "${V_ROWS[$i]}" "$SR_ST" "$SR_C" "" "${V_ROWS[$i]} $SR_ST"
			done
			;;
		4) pr_list_groups ;;
		5) pr_list_crashes ;;
		6) pr_list_rules ;;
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

item_key() { # sheet index -> IK (marks: processes on TOP, apps on APPS, dumps on CRASHES)
	case $1 in
	0) IK="p${X_PID[$2]:-}" ;;
	2)
		pr_safe "${A_NAME[$2]:-}"
		IK="a$SK"
		;;
	5)
		IK=""
		if (($2 >= CO_AT)); then
			pr_safe "${CO_F[$2 - CO_AT]:-}"
			IK="c$SK"
		fi
		;;
	*) IK="" ;;
	esac
}

prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=actions
	case $BK in pending | none)
		PRIM=refresh
		return
		;;
	esac
	sel_gi || {
		PRIM=refresh
		return
	}
	case $SHEET in
	2) PRIM="show processes" ;;
	3)
		case $GI in
		0 | 6) PRIM="top by cpu" ;;
		1 | 7) PRIM="top by memory" ;;
		5) PRIM="all processes" ;;
		*) PRIM=view ;;
		esac
		;;
	4) PRIM="its processes" ;;
	5)
		PRIM=view
		((GI == ROW_X)) && PRIM="read it with sudo"
		;;
	6)
		PRIM=edit
		((GI == ROW_X)) && PRIM="on / off"
		;;
	esac
}

# --- Detail pane ------------------------------------------------------------
pr_prio() { # nice field -> PRW (words)
	local v=$1
	case $v in
	p*)
		v=${v#p}
		case $v in
		4) PRW="$v (idle)" ;;
		6) PRW="$v (below normal)" ;;
		8) PRW="$v (normal)" ;;
		10) PRW="$v (above normal)" ;;
		13) PRW="$v (high)" ;;
		24) PRW="$v (realtime)" ;;
		*) PRW="base $v" ;;
		esac
		;;
	- | "") PRW="-" ;;
	*) PRW="nice $v" ;;
	esac
}

det_missing() {
	det_head "processes"
	if [[ $BK == pending ]]; then
		DL+=("${DI}reading the process table…${R}")
	else
		dl_wrap "$RE" "${BK_NOTE:-No process table on this system.}"
	fi
}

jump_to() { # process index -> JT : docker when it runs in a container
	local v
	JT=""
	((SHEET <= 1)) || return 0
	v="_PU_${X_PID[$1]}"
	[[ ${!v:-} == *"|"?* ]] && JT=docker
	return 0
}

det_proc() {
	local i=$1 p=${X_PID[$1]} v chain="" n=0 x u
	pr_stword "${X_ST[i]}" "$i"
	pr_short "${X_COMM[i]}"
	det_head "$SN"
	det_state "$SC" "$SW · pid $p"
	det_sub "resources"
	pr_pct "${X_CPU[i]}"
	det_spark_row cpu "_H_$p" "$PCT" 100
	kb_human "${X_RSS[i]}"
	pr_pct "${X_MEM[i]}"
	det_meter_row memory $((X_MEM[i] / 10)) "$KBH · $PCT"
	pr_det_ext "$i"
	det_sub "process"
	det_field user "${X_USER[i]:--}"
	det_field threads "${X_THR[i]:--}"
	pr_prio "${X_NICE[i]}"
	det_field priority "$PRW"
	pr_dur "${X_ET[i]}"
	det_field started "$DUR ago"
	pr_cputime "${X_ACC[i]}"
	det_field "cpu time" "$CT"
	x=$i
	while ((n < 4)); do
		v="_PX_${X_PPID[x]}"
		[[ -n ${!v:-} && ${X_PPID[x]} != "${X_PID[x]}" ]] || break
		x=${!v}
		pr_short "${X_COMM[x]}"
		chain+="${chain:+ < }$SN ${X_PID[x]}"
		n=$((n + 1))
	done
	det_sub "tree"
	det_field parent "${chain:-${X_PPID[i]:--}}"
	v="_PC_$p"
	n=0
	chain=""
	for x in ${!v:-}; do
		n=$((n + 1))
		pr_short "${X_COMM[x]}"
		chain+="${chain:+,}$SN ${X_PID[x]}"
	done
	((n > 0)) && det_list children "$chain" ","
	v="_PU_$p"
	if [[ -n ${!v:-} ]]; then
		u=${!v}
		[[ -n ${u%%|*} ]] && det_field service "${u%%|*}"
		x=${u#*|}
		if [[ -n $x ]]; then
			v="_PD_$x"
			det_field container "${!v:-$x}"
		fi
	fi
	v="_PQ_$p"
	[[ -n ${!v:-} ]] && det_field ports "${!v}"
	det_long command "${X_ARGS[i]}" 6
	if [[ $SW == zombie ]]; then
		pr_parent "$i"
		dl_wrap "$YE" "It has ended; $PARW has not collected it. K can ask that parent."
	fi
	cta_mark
	dl_cta "$SC" "$SW" "actions"
	jump_to "$i"
	if pr_wbk; then
		dl_keys "K|kill" "T|kill tree" "N|priority" "C|CPUs" "H|threads" "f|follow" "v|view"
	elif [[ $SW == zombie ]]; then
		dl_keys "K|ask its parent" "v|view"
	elif [[ $SW == stopped ]]; then
		dl_keys "t|resume" "K|kill" "x|signal" "N|nice" "T|kill tree" "f|follow" "v|view" ${JT:+"O|open $JT"}
	else
		dl_keys "K|kill" "x|signal" "t|pause" "N|nice" "C|CPUs" "I|i/o" "T|kill tree" "H|threads" "D|trace" "f|follow" "v|view" ${JT:+"O|open $JT"}
	fi
}

det_app() {
	local a=$1 code=d p v lst="" n=0
	pr_short "${A_NAME[a]}"
	det_head "$SN"
	if ((A_CPU[a] >= 800)); then code=r; elif ((A_CPU[a] >= 250)); then code=y; elif ((A_CPU[a] > 0)); then code=g; fi
	det_state "$code" "${A_N[a]} process(es)"
	pr_pct "${A_CPU[a]}"
	pr_safe "${A_NAME[a]}"
	det_spark_row cpu "_H_a_$SK" "$PCT" 100
	kb_human "${A_RSS[a]}"
	pr_pct "${A_MEM[a]}"
	det_meter_row memory $((A_MEM[a] / 10)) "$KBH · $PCT"
	# CPU per process of the app, one bar each (scale 100 %).
	local -a bars=()
	for p in ${A_PIDS[a]}; do
		pr_idx "$p" || continue
		pr_pct "${X_CPU[PI]}"
		bars+=("$p|${X_CPU[PI]}|$PCT")
		n=$((n + 1))
		((n >= 24)) && break
	done
	((${#bars[@]})) && det_sub "cpu per process"
	det_bars 1000 ${bars[@]+"${bars[@]}"}
	pr_oom_n "${A_NAME[a]}"
	[[ -n $OOMN ]] && det_field oom "killed for memory $OOMN time(s)"
	v=""
	for p in ${A_PIDS[a]}; do
		pr_idx "$p" || continue
		[[ " $v " == *" ${X_USER[PI]} "* ]] || v+="${v:+ }${X_USER[PI]}"
	done
	det_field users "${v:--}"
	cta_mark
	dl_cta "$code" "${A_N[a]} running" "show processes"
	if pr_wbk; then
		dl_keys "Space|mark" "K|kill all" "N|priority" "S|sort"
	else
		dl_keys "Space|mark" "K|kill all" "x|signal all" "t|pause all" "N|nice" "S|sort"
	fi
}

det_sys() {
	local r=$1 p=0 i n=0 l t
	sys_row "$r"
	det_head "${V_ROWS[$r]}"
	case $r in
	0)
		pr_pct "$SY_CPU"
		det_meter_row usage $((SY_CPU / 10)) "$PCT"
		det_spark_row history H_SCPU "$PCT" 100
		det_field cores "$SY_NCPU"
		[[ -n $SY_LOAD && $SY_LOAD != - ]] && det_field load "$SY_LOAD"
		;;
	1)
		((SY_MT > 0)) && p=$(((SY_MT - SY_MA) * 100 / SY_MT))
		det_meter_row used "$p" "${p}%"
		det_spark_row history H_SMEM "${p}%" 100
		kb_human $((SY_MT - SY_MA))
		t=$KBH
		kb_human "$SY_MT"
		det_field "in use" "$t of $KBH"
		kb_human "$SY_MA"
		det_field avail "$KBH"
		;;
	2)
		if ((SY_ST > 0)); then
			p=$(((SY_ST - SY_SF) * 100 / SY_ST))
			det_meter_row used "$p" "${p}%"
			kb_human $((SY_ST - SY_SF))
			t=$KBH
			kb_human "$SY_ST"
			det_field "in use" "$t of $KBH"
		else
			det_field swap "none configured"
		fi
		;;
	3)
		det_field "1/5/15m" "${SY_LOAD:--}"
		det_field cores "$SY_NCPU"
		dl_wrap "$TX" "Load is the number of processes running or waiting; above the core count the machine is saturated."
		;;
	4)
		pr_dur "$SY_UP"
		det_field up "$DUR"
		;;
	5)
		det_field total "$SY_NP"
		det_field running "$SY_NR"
		det_field stopped "$SY_NS"
		det_field zombie "$SY_NZ"
		det_field threads "$SY_NT"
		det_field users "$SY_NU"
		det_stack states "running|$SY_NR|g|$SY_NR" "sleeping|$((SY_NP - SY_NR - SY_NS - SY_NZ))|d|$((SY_NP - SY_NR - SY_NS - SY_NZ))" \
			"stopped|$SY_NS|y|$SY_NS" "zombie|$SY_NZ|r|$SY_NZ"
		((SY_NZ > 0)) && pr_det_zombies
		;;
	8 | 9 | 10) pr_det_psi "$r" ;;
	6 | 7)
		# The top processes as bars: CPU on a 100 % scale, memory against
		# the largest resident set shown.
		local -a bars=()
		if ((r == 6)); then l=$ORD_c; else l=$ORD_m; fi
		for i in $l; do
			((X_K[i] == 1)) && continue
			pr_short "${X_COMM[i]}"
			if ((r == 6)); then
				pr_pct "${X_CPU[i]}"
				bars+=("$SN ${X_PID[i]}|${X_CPU[i]}|$PCT")
			else
				kb_human "${X_RSS[i]}"
				bars+=("$SN ${X_PID[i]}|${X_RSS[i]}|$KBH")
			fi
			n=$((n + 1))
			((n >= 12)) && break
		done
		if ((r == 6)); then det_bars 1000 ${bars[@]+"${bars[@]}"}; else det_bars 0 ${bars[@]+"${bars[@]}"}; fi
		;;
	esac
	cta_mark
	prim_label
	dl_cta "$SR_C" "$SR_ST" "$PRIM"
	dl_keys "A|auto" "r|refresh"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $BK == pending || $BK == none ]]; then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_head "processes"
		if [[ -n $QUERY ]]; then
			DL+=("${DI}nothing matches “${QUERY}”${R}")
		elif ((SHEET == 4)); then
			pr_cg_empty
			dl_wrap "$DI" "$EMSG"
		elif ((MINE)); then
			DL+=("${DI}none of yours here — m shows all${R}")
		else
			DL+=("${DI}nothing here${R}")
		fi
		return
	fi
	case $SHEET in
	0 | 1) det_proc "$GI" ;;
	2) det_app "$GI" ;;
	3) det_sys "$GI" ;;
	4) pr_det_group "$GI" ;;
	5) pr_det_crash "$GI" ;;
	6) pr_det_rule "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("K|kill" "x|signal" "t|pause" "N|nice" "T|tree" "S|sort" "C|CPUs" "H|threads" "D|trace" "f|follow" "m|mine" "v|view" "A|auto") ;;
	1) KK=("Space|fold" "K|kill" "T|tree" "f|follow" "x|signal" "a|unfold" "v|view" "A|auto") ;;
	2) KK=("Space|mark" "K|kill all" "x|signal" "S|sort" "A|auto") ;;
	3) KK=("A|auto" "p|kernel" "w|what ran at") ;;
	4) KK=("v|files" "A|auto") ;;
	5) KK=("Space|mark" "d|delete dump" "c|delete old" "v|view") ;;
	6) KK=("i|new rule" "e|edit" "d|delete" "t|schedule" "E|file") ;;
	esac
}

pr_sort_word() { # key -> SW2
	case $1 in
	c) SW2=cpu ;;
	m) SW2=memory ;;
	p) SW2=pid ;;
	n) SW2=name ;;
	i) SW2="i/o" ;;
	w) SW2=swap ;;
	f) SW2="open files" ;;
	t) SW2="cpu time" ;;
	k) SW2=count ;;
	esac
}

sheet_legend() { # the longest form that fits COLS (flags last to go)
	local x="" w=$((COLS - 4)) lc lp sc sp
	if ((SHEET == 3)); then
		lc="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} high  ${R}${RE}●${R}${DI} critical${R}"
		lp="  ● ok  ● high  ● critical"
		sc=$lc sp=$lp
	elif ((SHEET == 4)); then
		lc="  ${YE}●${R}${DI} near its limit / had kills  ○ quiet${R}"
		lp="  ● near its limit / had kills  ○ quiet"
		sc="  ${YE}●${R}${DI} near limit / kills  ○ quiet${R}"
		sp="  ● near limit / kills  ○ quiet"
	elif ((SHEET == 5)); then
		lc="  ${RE}●${R}${DI} today  ${R}${YE}●${R}${DI} earlier / others can read it${R}"
		lp="  ● today  ● earlier / others can read it"
		sc="  ${RE}●${R}${DI} today  ${R}${YE}●${R}${DI} look${R}"
		sp="  ● today  ● look"
	elif ((SHEET == 6)); then
		lc="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} waiting  ${R}${RE}●${R}${DI} broken${R}"
		lp="  ● fine  ● waiting  ● broken"
		sc=$lc sp=$lp
	else
		lc="  ${GR}●${R}${DI} active  ${R}${YE}●${R}${DI} heavy / stopped  ${R}${RE}●${R}${DI} hot / zombie  ○ idle${R}"
		lp="  ● active  ● heavy / stopped  ● hot / zombie  ○ idle"
		sc="  ${GR}●${R}${DI} active ${R}${YE}●${R}${DI} heavy ${R}${RE}●${R}${DI} hot ○ idle${R}"
		sp="  ● active ● heavy ● hot ○ idle"
	fi
	case $SHEET in
	0)
		pr_sort_word "$SORT_T"
		x="by $SW2"
		;;
	2)
		pr_sort_word "$SORT_A"
		x="by $SW2"
		;;
	esac
	((MINE)) && x+="${x:+ · }mine"
	[[ -n $FOLLOW ]] && x+="${x:+ · }following $FOLLOW"
	ST_C=$lc ST_P=$lp
	if [[ -n $x ]]; then
		if ((${#lp} + 5 + ${#x} <= w)); then
			ST_C+="${DI}  ·  ${x}${R}" ST_P+="  ·  ${x}"
		elif ((${#sp} + 5 + ${#x} <= w)); then
			ST_C="${sc}${DI}  ·  ${x}${R}" ST_P="${sp}  ·  ${x}"
		else
			ST_C=$sc ST_P=$sp
		fi
	fi
	if ((${#ST_P} > w)); then
		ST_C=$sc ST_P=$sp
	fi
	return 0
}

sheet_counts() {
	local f=0 r
	case $SHEET in
	0) CNP="${COUNT} shown  ·  ${SY_NR} running" ;;
	1)
		for ((r = 0; r < ${#T_NF[@]}; r++)); do ((T_NF[r] > 0)) && f=$((f + 1)); done
		CNP="${COUNT} shown  ·  ${f} folded"
		;;
	2) CNP="${COUNT} apps" ;;
	4) CNP="${COUNT} groups" ;;
	5) CNP="${#O_T[@]} killed for memory  ·  ${#CO_T[@]} dumps" ;;
	6) CNP="${#RU_KIND[@]} rules" ;;
	*) CNP="${SY_NP} processes  ·  ${SY_NU} users" ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local au=off mp=0
	((AUTO > 0)) && au="${AUTO}s"
	case $BK in
	pending)
		H2P="processes …"
		H2="${DI}${H2P}${R}"
		;;
	none)
		H2P="no process table"
		H2="${RE}${H2P}${R}"
		;;
	*)
		((SY_MT > 0)) && mp=$(((SY_MT - SY_MA) * 100 / SY_MT))
		pr_pct "$SY_CPU"
		H2P="${SY_NCPU} cores  ·  cpu ${PCT}  ·  mem ${mp}%  ·  auto $au"
		(($1 < 100)) && H2P="cpu ${PCT}  ·  mem ${mp}%  ·  $au"
		H2="${DI}${H2P}${R}"
		;;
	esac
}

empty_msg() {
	case $BK in
	pending) EMSG="reading processes…" ;;
	none) EMSG="no process table — r retries" ;;
	*)
		if [[ -n $QUERY ]]; then
			EMSG="nothing matches “${QUERY}” — Esc clears"
		elif ((SHEET == 4)); then
			pr_cg_empty
		else
			EMSG="nothing here"
		fi
		;;
	esac
}

NEXT_SCAN=quick
on_return() {
	local m=$NEXT_SCAN
	NEXT_SCAN=quick
	start_scan "" "$m"
}

cmd_label() { # cmd... -> SHOWN, as the user would type it (sudo when it applies)
	local pre="" w
	case $1 in
	sc_cron_put) SHOWN="crontab: add the line  $3 $4 # $2" && return ;;
	sc_win_put)
		w="/TN $2 /TR $3"
		shift 3
		SHOWN="schtasks /Create /F $* $w"
		return
		;;
	sc_remove)
		if [[ $SC_BE == schtasks ]]; then SHOWN="schtasks /Delete /F /TN $2"; else SHOWN="crontab: remove the line ending in  # $2"; fi
		return
		;;
	as_root)
		pre=${SUDO:+sudo }
		shift
		;;
	esac
	case $1 in wcmd) set -- "${@:2}" ;; esac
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}7${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      actions menu · apps: its processes"
		"${B}/${R}              search (pid, name, user, command)"
		""
		"${A}act${R}            ${B}K${R} kill: TERM, wait 3 s, then KILL"
		"               ${B}x${R} any signal ${DI}·${R} ${B}t${R} pause / resume"
		"               ${B}N${R} nice / priority ${DI}·${R} ${B}C${R} CPUs ${DI}·${R} ${B}I${R} I/O priority"
		"               ${B}T${R} kill the whole tree ${DI}·${R} ${B}H${R} threads ${DI}·${R} ${B}D${R} trace"
		"${A}marks${R}          ${B}Space${R} mark (top, apps) ${DI}·${R} ${B}a${R} all ${DI}·${R} ${B}Esc${R} none"
		"${A}tree${R}           ${B}Space${R} fold ${DI}·${R} ${B}a${R} unfold all ${DI}·${R} ${B}f${R} follow a subtree"
		"${A}view${R}           ${B}S${R} sort ${DI}·${R} ${B}m${R} only mine ${DI}·${R} ${B}p${R} kernel / system"
		"               ${B}v${R} details ${DI}·${R} ${B}A${R} auto-refresh ${DI}·${R} ${B}r${R} refresh"
		"               ${B}O${R} open docker ${DI}·${R} ${B}w${R} what ran at a time (metrics)"
		"${A}crashes${R}        ${B}d${R} delete dumps ${DI}·${R} ${B}c${R} delete old ones"
		"${A}rules${R}          ${B}i${R} ${B}e${R} ${B}d${R} new, edit, delete ${DI}·${R} ${B}E${R} file ${DI}·${R} ${B}t${R} schedule"
		"${A}safety${R}         pid 1 and this toolbox are refused; system"
		"               processes and your session need the pid typed"
		""
		"${B}s${R}              settings (accent, colors, layout)"
		"${B}?${R}              toggle this help"
		"${leave[@]}"
		""
	)
	help_box
}

# --- Actions ----------------------------------------------------------------
need_bk() {
	case $BK in
	pending)
		toast "still reading the process table" "$YE"
		return 1
		;;
	none)
		toast "${BK_NOTE:-no process table}" "$RE"
		return 1
		;;
	esac
	return 0
}

pr_targets() { # -> TGT (indices): marked rows, else the selection (apps: its members)
	local i k p
	TGT=()
	if [[ $MARKS != " " ]] && ((SHEET == 0 || SHEET == 2)); then
		if ((SHEET == 0)); then
			for ((i = 0; i < ${#X_PID[@]}; i++)); do
				[[ $MARKS == *" p${X_PID[i]} "* ]] && TGT+=("$i")
			done
		else
			for ((i = 0; i < ${#A_NAME[@]}; i++)); do
				item_key 2 "$i"
				[[ $MARKS == *" $IK "* ]] || continue
				for p in ${A_PIDS[i]}; do pr_idx "$p" && TGT+=("$PI"); done
			done
		fi
		((${#TGT[@]})) && return 0
	fi
	sel_gi || return 1
	case $SHEET in
	0 | 1) TGT=("$GI") ;;
	2) for p in ${A_PIDS[GI]}; do pr_idx "$p" && TGT+=("$PI"); done ;;
	*) return 1 ;;
	esac
	((${#TGT[@]}))
}

pr_own_sets() { # -> OWNS (this toolbox and its children) ANCS (its ancestors)
	local x n=0 v
	OWNS=" " ANCS=" "
	pr_idx "$MYPID" || return 0
	x=$PI
	pr_desc "$x"
	OWNS=" $x${DESC}"
	while ((n < 64)); do
		v="_PX_${X_PPID[x]}"
		[[ -n ${!v:-} && ${X_PPID[x]} != "${X_PID[x]}" ]] || break
		x=${!v}
		ANCS+="$x "
		n=$((n + 1))
	done
}

pr_guard() { # idx -> GL (0 ok, 1 refused, 2 pid must be typed) and GMSG
	local i=$1 p=${X_PID[$1]} n=${X_COMM[$1]}
	GL=0 GMSG=""
	local mode=bsd
	if pr_wbk; then mode=win; elif [[ $BK == linux ]]; then mode=linux; fi
	if pk_sys_pid "$p" "$mode"; then
		GL=1 GMSG="pid $p is the system itself"
	elif ((X_K[i] == 1)); then
		GL=1 GMSG="$n is a kernel thread"
	elif [[ $OWNS == *" $i "* ]]; then
		GL=1 GMSG="that is this toolbox"
	elif [[ $ANCS == *" $i "* ]]; then
		GL=2 GMSG="$n ($p) carries this session (your shell, terminal or SSH login)"
	elif pk_critical "$n"; then
		GL=2 GMSG="$n is a system process; losing it can take the machine down"
	fi
}

pr_check() { # destructive? -> filters TGT through the guards (open terminal)
	# -> TGT (allowed), TYPED (1 when a typed pid / count is needed)
	local i keep=()
	TYPED=0
	pr_own_sets
	for i in "${TGT[@]}"; do
		pr_guard "$i"
		case $GL in
		1) printf '  %sskipped %s (pid %s): %s.%s\n' "$RE" "${X_COMM[i]}" "${X_PID[i]}" "$GMSG" "$R" ;;
		2)
			printf '  %s%s.%s\n' "$YE" "$GMSG" "$R"
			TYPED=1
			keep+=("$i")
			;;
		*) keep+=("$i") ;;
		esac
	done
	TGT=(${keep[@]+"${keep[@]}"})
	((${#TGT[@]}))
}

pr_go() { # verb : the confirmation (typed pid / count when TYPED) -> 0 to go ahead
	local want
	if ((TYPED)); then
		if ((${#TGT[@]} == 1)); then want=${X_PID[${TGT[0]}]}; else want=${#TGT[@]}; fi
		if ((${#TGT[@]} == 1)); then
			pk_typed "$want" "  Type the pid ($want) to $1 it: "
		else
			pk_typed "$want" "  Type the number of processes ($want) to $1 them: "
		fi
		return
	fi
	if ((${#TGT[@]} == 1)); then
		confirm_yes "  $1 ${X_COMM[${TGT[0]}]} (pid ${X_PID[${TGT[0]}]})? [y/N] "
	else
		confirm_yes "  $1 these ${#TGT[@]} processes? [y/N] "
	fi
}

pr_print_targets() { # (open terminal) up to 12 rows of what is about to be acted on
	local i n=0
	printf '  %s%7s  %-10s %7s %8s  %s%s\n' "$DI" PID USER CPU MEM NAME "$R"
	for i in "${TGT[@]}"; do
		if ((n >= 12)); then
			printf '  … and %d more\n' $((${#TGT[@]} - 12))
			break
		fi
		pr_pct "${X_CPU[i]}"
		pr_kb "${X_RSS[i]}"
		printf '  %7s  %-10.10s %7s %8s  %s\n' "${X_PID[i]}" "${X_USER[i]}" "$PCT" "$KBX" "${X_ARGS[i]:0:60}"
		n=$((n + 1))
	done
	printf '\n'
}

pr_send() { # SIGNAL idx... : one command per owner group (sudo for other users)
	local sig=$1 i rc=0 p
	shift
	local -a mine=() other=() pairs=()
	# The table is as old as the last scan: signal a pid only while it is
	# still that program (lib/procs.sh, pid reuse).
	for i in "$@"; do pairs+=("${X_PID[i]}" "${X_COMM[i]}"); done
	pk_keep_same ${pairs[@]+"${pairs[@]}"}
	if [[ -n $PK_GONE ]]; then
		printf '  %sskipped pid %s— ended or another process now (r scans again).%s\n' "$YE" "$PK_GONE" "$R"
		rc=1
	fi
	for i in "$@"; do
		p=${X_PID[i]}
		[[ " $PK_GONE" == *" $p "* ]] && continue
		if pr_wbk || [[ ${EUID:-1} == 0 || ${X_USER[i]} == "$ME" ]]; then mine+=("$p"); else other+=("$p"); fi
	done
	if pr_wbk; then
		((${#mine[@]})) || return $rc
		pk_signal_argv "$sig" ${mine[@]+"${mine[@]}"}
		run_shown "${PKC[@]}" || rc=1
		return $rc
	fi
	if ((${#mine[@]})); then
		pk_signal_argv "$sig" "${mine[@]}"
		run_shown "${PKC[@]}" || rc=1
	fi
	if ((${#other[@]})); then
		if [[ -n $SUDO ]]; then
			pk_signal_argv "$sig" "${other[@]}"
			run_shown as_root "${PKC[@]}" || rc=1
		else
			printf '  %sno sudo: cannot signal other users'"'"' processes (%s).%s\n' "$RE" "${other[*]}" "$R"
			rc=1
		fi
	fi
	return $rc
}

pr_fresh() { # TGT -> TGT without rows whose pid ended or is another program now; 1 when none is left
	local i
	local -a pairs=() keep=()
	for i in ${TGT[@]+"${TGT[@]}"}; do pairs+=("${X_PID[i]}" "${X_COMM[i]}"); done
	pk_keep_same ${pairs[@]+"${pairs[@]}"}
	for i in ${TGT[@]+"${TGT[@]}"}; do
		[[ " $PK_GONE" == *" ${X_PID[i]} "* ]] || keep+=("$i")
	done
	TGT=(${keep[@]+"${keep[@]}"})
	((${#TGT[@]}))
}

pr_pids_of() { # idx... -> PIDS ("p p p")
	local i
	PIDS=""
	for i in "$@"; do PIDS+="${X_PID[i]} "; done
}

pr_send_pids() { # SIGNAL pid... : pr_send for pids (pk_escalate's sender)
	local sig=$1 p
	local -a ix=()
	shift
	for p in "$@"; do pr_idx "$p" && ix+=("$PI"); done
	((${#ix[@]})) || return 0
	pr_send "$sig" "${ix[@]}"
}

kill_body() { # (open terminal, TGT set) TERM, wait, offer KILL, close
	pr_check || {
		term_close "nothing to kill" "$YE"
		return
	}
	if ! pr_go "End"; then
		printf '  cancelled — nothing was sent.\n'
		term_close "kill cancelled"
		return
	fi
	printf '\n'
	pr_pids_of "${TGT[@]}"
	MARKS=" "
	pk_escalate pr_send_pids "$PIDS"
	case $PK_RES in
	ended) term_close "✔ ${#TGT[@]} process(es) ended" "$GR" ;;
	forced) term_close "✔ ${#TGT[@]} process(es) ended (forced)" "$GR" ;;
	kept) term_close "still running: $SURV" "$YE" ;;
	*) term_close "✖ survived KILL: $SURV" "$RE" ;;
	esac
}

do_kill() { # K
	need_bk || return
	action_busy && return
	((SHEET >= 3)) && {
		not_here K "select a process (top, tree or apps)"
		return
	}
	pr_targets || return
	if ((${#TGT[@]} == 1)) && [[ ${X_ST[TGT[0]]} == Z* ]]; then
		term_open "Zombie — ${X_COMM[TGT[0]]} (pid ${X_PID[TGT[0]]})"
		zombie_body "${TGT[0]}"
		return
	fi
	term_open "Kill — ${#TGT[@]} process(es)"
	pr_print_targets
	kill_body
}

SIGS=(HUP INT TERM KILL STOP CONT USR1 USR2 QUIT)
SIGW=("hang up / reload config" "interrupt (like Ctrl-C)" "ask it to quit" "force quit (no cleanup)" "pause" "resume" "user signal 1" "user signal 2" "quit with a core dump")

signal_body() { # (open terminal, TGT set) pick a signal, guard, send
	local a i sig=""
	if pr_wbk; then
		printf '  Windows has no signals: 1 TERM (close) · 2 KILL (force, /F).\n\n'
		ask a "  Choice [1/2, empty cancels]: "
		case $a in 1 | TERM | term) sig=TERM ;; 2 | KILL | kill) sig=KILL ;; esac
	else
		for ((i = 0; i < ${#SIGS[@]}; i++)); do printf '  %s%d%s  %-5s %s%s%s\n' "$B" $((i + 1)) "$R" "${SIGS[i]}" "$DI" "${SIGW[i]}" "$R"; done
		printf '\n'
		ask a "  Signal (number or name, empty cancels): "
		a=${a#SIG}
		a=${a#sig}
		if [[ $a =~ ^[1-9]$ ]]; then
			sig=${SIGS[$((a - 1))]}
		else
			for i in "${SIGS[@]}"; do
				shopt -s nocasematch
				[[ $a == "$i" ]] && sig=$i
				shopt -u nocasematch
			done
		fi
	fi
	if [[ -z $sig ]]; then
		printf '  cancelled.\n'
		term_close "no signal sent"
		return
	fi
	pr_check || {
		term_close "nothing to signal" "$YE"
		return
	}
	if [[ $sig != CONT ]] && ! pr_go "Send $sig to"; then
		printf '  cancelled — nothing was sent.\n'
		term_close "signal cancelled"
		return
	fi
	printf '\n'
	MARKS=" "
	if pr_send "$sig" "${TGT[@]}"; then
		term_close "✔ $sig sent to ${#TGT[@]} process(es)" "$GR"
	else
		term_close "✖ $sig failed for some processes" "$RE"
	fi
}

do_signal() { # x
	need_bk || return
	action_busy && return
	((SHEET >= 3)) && {
		not_here x "select a process"
		return
	}
	pr_targets || return
	term_open "Signal — ${#TGT[@]} process(es)"
	pr_print_targets
	signal_body
}

pr_pause_sig() { # -> PSIG (CONT when every target is stopped, else STOP)
	local i
	PSIG=CONT
	for i in "${TGT[@]}"; do [[ ${X_ST[i]} == [Tt]* ]] || PSIG=STOP; done
}

do_pause() { # t : STOP / CONT
	if ((SHEET == 6)); then
		do_schedule
		return
	fi
	need_bk || return
	action_busy && return
	if pr_wbk; then
		toast "t: pausing a process is not available on Windows" "$YE"
		return
	fi
	((SHEET >= 3)) && {
		not_here t "select a process"
		return
	}
	pr_targets || return
	pr_pause_sig
	local i quiet=1
	pr_own_sets
	for i in "${TGT[@]}"; do
		pr_guard "$i"
		((GL == 0)) || quiet=0
		[[ ${EUID:-1} == 0 || ${X_USER[i]} == "$ME" ]] || quiet=0
	done
	if ((quiet)); then
		pr_fresh || {
			toast "that process has ended — r scans again" "$YE"
			return
		}
		pr_pids_of "${TGT[@]}"
		MARKS=" "
		local w=paused
		[[ $PSIG == CONT ]] && w=resumed
		# shellcheck disable=SC2086
		quick "sending ${PSIG}…" "$w ${#TGT[@]} process(es)" kill -s "$PSIG" $PIDS
		return
	fi
	term_open "$PSIG — ${#TGT[@]} process(es)"
	pr_print_targets
	pr_check || {
		term_close "nothing to pause" "$YE"
		return
	}
	if [[ $PSIG == STOP ]] && ! pr_go "Pause"; then
		term_close "pause cancelled"
		return
	fi
	printf '\n'
	MARKS=" "
	if pr_send "$PSIG" "${TGT[@]}"; then term_close "✔ $PSIG sent" "$GR"; else term_close "✖ $PSIG failed" "$RE"; fi
}

nice_body() { # (open terminal, TGT set) new nice / Windows priority class
	local a i cur="" lo=99 root=0 cls
	if pr_wbk; then
		printf '  Priority class: 1 idle · 2 below normal · 3 normal · 4 above normal · 5 high\n\n'
		ask a "  Choice [1-5, empty cancels]: "
		case $a in 1) cls=Idle ;; 2) cls=BelowNormal ;; 3) cls=Normal ;; 4) cls=AboveNormal ;; 5) cls=High ;; *)
			term_close "priority unchanged"
			return
			;;
		esac
		pr_check || {
			term_close "nothing to change" "$YE"
			return
		}
		pr_pids_of "${TGT[@]}"
		local ids=${PIDS% }
		ids=${ids// /,}
		printf '\n'
		MARKS=" "
		if run_shown wcmd powershell.exe -NoProfile -NonInteractive -Command "Get-Process -Id $ids | ForEach-Object { \$_.PriorityClass = '$cls' }"; then
			term_close "✔ priority $cls" "$GR"
		else
			term_close "✖ could not change the priority (elevation may be needed)" "$RE"
		fi
		return
	fi
	for i in "${TGT[@]}"; do
		[[ ${X_NICE[i]} =~ ^-?[0-9]+$ ]] && ((X_NICE[i] < lo)) && lo=${X_NICE[i]}
		[[ ${EUID:-1} == 0 || ${X_USER[i]} == "$ME" ]] || root=1
	done
	((${#TGT[@]} == 1)) && cur=${X_NICE[${TGT[0]}]}
	printf '  nice runs from -20 (most CPU) to 19 (least). Lowering it needs root.\n\n'
	ask a "  New nice value${cur:+ (now $cur)}: "
	if ! [[ $a =~ ^-?[0-9]+$ ]] || ((a < -20 || a > 19)); then
		printf '  %s"%s" is not a value from -20 to 19 — unchanged.%s\n' "$YE" "$a" "$R"
		term_close "nice unchanged"
		return
	fi
	((lo != 99 && a < lo)) && root=1
	pr_check || {
		term_close "nothing to change" "$YE"
		return
	}
	if ((TYPED)) && ! pr_go "Renice"; then
		term_close "nice unchanged"
		return
	fi
	pr_fresh || {
		printf '  %sThat process has ended or its pid is another program now — unchanged.%s\n' "$YE" "$R"
		term_close "nice unchanged — r scans again" "$YE"
		return
	}
	pr_pids_of "${TGT[@]}"
	printf '\n'
	MARKS=" "
	# The absolute form (no -n) means the same on util-linux, busybox and BSD.
	local -a cmd=(renice "$a" -p)
	# shellcheck disable=SC2206
	cmd+=($PIDS)
	if ((root)) && [[ ${EUID:-1} != 0 ]]; then
		if [[ -z $SUDO ]]; then
			printf '  %sThat needs root and sudo is missing.%s\n' "$RE" "$R"
			term_close "nice unchanged (needs root)" "$RE"
			return
		fi
		cmd=(as_root "${cmd[@]}")
	fi
	if run_shown "${cmd[@]}"; then term_close "✔ nice $a" "$GR"; else term_close "✖ renice failed" "$RE"; fi
}

do_nice() { # N
	need_bk || return
	action_busy && return
	((SHEET >= 3)) && {
		not_here N "select a process"
		return
	}
	pr_targets || return
	term_open "Priority — ${#TGT[@]} process(es)"
	pr_print_targets
	nice_body
}

tree_body() { # (open terminal, GI = the root) TERM the subtree, then KILL
	local root=$1 i
	pr_desc "$root"
	TGT=("$root")
	for i in $DESC; do TGT+=("$i"); done
	pr_print_targets
	pr_own_sets
	pr_guard "$root"
	if ((GL == 1)); then
		printf '  %s%s — not killed.%s
' "$RE" "$GMSG" "$R"
		term_close "refused: $GMSG" "$RE"
		return
	fi
	if pr_wbk; then # taskkill /T takes the whole tree: nothing in it may be refused
		for i in "${TGT[@]}"; do
			pr_guard "$i"
			((GL == 1)) || continue
			printf '  %sthe tree holds %s (%s) — not killed.%s
' "$RE" "${X_COMM[i]}" "$GMSG" "$R"
			term_close "refused: the tree holds a protected process" "$RE"
			return
		done
	fi
	pr_check || {
		term_close "nothing to kill" "$YE"
		return
	}
	if ! pr_go "End"; then
		printf '  cancelled — nothing was sent.\n'
		term_close "kill cancelled"
		return
	fi
	printf '\n'
	if pr_wbk; then
		pr_send TREE "$root"
		pr_pids_of "${TGT[@]}"
		if ! pk_wait_gone "$PIDS" 3; then
			printf '  %sStill running: %s%s\n' "$YE" "$SURV" "$R"
			if confirm_yes "  Force the tree (taskkill /F /T)? [y/N] "; then pr_send TREEKILL "$root"; fi
		fi
		pk_alive_many "$PIDS"
	else
		# Children first, so a parent cannot respawn them in between.
		local -a rev=()
		for ((i = ${#TGT[@]} - 1; i >= 0; i--)); do rev+=("${TGT[i]}"); done
		pr_send TERM "${rev[@]}"
		pr_pids_of "${TGT[@]}"
		if ! pk_wait_gone "$PIDS" 3; then
			printf '  %sStill running after 3 s: %s%s\n' "$YE" "$SURV" "$R"
			if confirm_yes "  Force them (KILL)? [y/N] "; then
				local -a again=()
				for i in "${rev[@]}"; do [[ " $SURV " == *" ${X_PID[i]} "* ]] && again+=("$i"); done
				pr_send KILL "${again[@]}"
				pk_wait_gone "$SURV" 3
			fi
		fi
	fi
	if [[ -z $SURV ]]; then
		term_close "✔ tree of ${#TGT[@]} process(es) ended" "$GR"
	else
		term_close "still running: $SURV" "$YE"
	fi
}

do_tree() { # T
	need_bk || return
	action_busy && return
	((SHEET <= 1)) || {
		not_here T "select a process on top or tree"
		return
	}
	sel_gi || return
	term_open "Kill tree — ${X_COMM[GI]} (pid ${X_PID[GI]})"
	tree_body "$GI"
}

pr_view() { # idx : everything about one process (paged)
	local i=$1 p=${X_PID[$1]} o v
	printf 'PROCESS %s  (%s)\n\n' "$p" "${X_COMM[i]}"
	pr_pct "${X_CPU[i]}"
	printf '  cpu       %s\n' "$PCT"
	pr_kb "${X_RSS[i]}"
	printf '  memory    %s\n  user      %s\n  parent    %s\n  threads   %s\n' "$KBX" "${X_USER[i]}" "${X_PPID[i]}" "${X_THR[i]}"
	pr_dur "${X_ET[i]}"
	printf '  started   %s ago\n' "$DUR"
	pr_cputime "${X_ACC[i]}"
	printf '  cpu time  %s\n' "$CT"
	printf '\nCommand line:\n  %s\n' "${X_ARGS[i]}"
	v="_PC_$p"
	if [[ -n ${!v:-} ]]; then
		printf '\nChildren:\n'
		for o in ${!v}; do printf '  %7s  %s\n' "${X_PID[o]}" "${X_ARGS[o]:0:70}"; done
	fi
	v="_PQ_$p"
	[[ -n ${!v:-} ]] && printf '\nListening:  %s\n' "${!v}"
	if pr_wbk; then
		printf '\n'
		wcmd tasklist.exe /V /FO LIST /FI "PID eq $p" 2>/dev/null | tr -d '\r'
		wcmd tasklist.exe /SVC /FO LIST /FI "PID eq $p" 2>/dev/null | tr -d '\r' | while IFS= read -r o; do
			case $o in Services:*) printf '%s\n' "$o" ;; esac
		done
	elif [[ -r /proc/$p/status ]]; then
		printf '\n/proc/%s/status:\n' "$p"
		while IFS= read -r o; do
			case $o in Name:* | State:* | Tgid:* | PPid:* | Uid:* | Gid:* | Threads:* | VmPeak:* | VmSize:* | VmRSS:* | VmSwap:* | voluntary_ctxt_switches:* | nonvoluntary_ctxt_switches:*) printf '  %s\n' "$o" ;; esac
		done <"/proc/$p/status"
		o=$(readlink "/proc/$p/cwd" 2>/dev/null) && printf '  cwd:\t%s\n' "$o"
		o=$(readlink "/proc/$p/exe" 2>/dev/null) && printf '  exe:\t%s\n' "$o"
		if [[ -r /proc/$p/fd ]]; then
			o=0
			for v in /proc/"$p"/fd/*; do o=$((o + 1)); done
			printf '  open fds:\t%s\n' "$o"
		fi
		[[ -r /proc/$p/limits ]] && while IFS= read -r o; do
			case $o in "Max open files"* | "Max processes"*) printf '  %s\n' "$o" ;; esac
		done <"/proc/$p/limits"
		[[ -r /proc/$p/cgroup ]] && printf '\ncgroup:\n' && sed 's/^/  /' "/proc/$p/cgroup" 2>/dev/null
	else
		printf '\n'
		ps -o pid,ppid,user,nice,pri,etime,time,state,rss,vsz,command -p "$p" 2>/dev/null
		if command -v lsof >/dev/null 2>&1; then
			printf '\nOpen files (lsof -p %s):\n' "$p"
			lsof -nP -p "$p" 2>/dev/null
		fi
	fi
}

do_view() { # v
	need_bk || return
	action_busy && return
	((SHEET == 3)) && {
		term_open "System"
		page pr_sysview
		term_close
		return
	}
	if ((SHEET > 3)); then
		sel_gi || return
		case $SHEET in
		4) do_group ;;
		5) do_crash ;;
		*) not_here v "e edits the rule" ;;
		esac
		return
	fi
	pr_targets || return
	local i=${TGT[0]}
	((SHEET == 2)) && sel_gi && {
		term_open "App — ${A_NAME[GI]}"
		page pr_appview "$GI"
		term_close
		return
	}
	term_open "View — ${X_COMM[i]} (pid ${X_PID[i]})"
	page pr_view "$i"
	term_close
}

pr_appview() { # app index
	local a=$1 p
	printf 'APP %s — %s process(es)\n\n' "${A_NAME[a]}" "${A_N[a]}"
	printf '  %7s  %-10s %7s %8s  %s\n' PID USER CPU MEM COMMAND
	for p in ${A_PIDS[a]}; do
		pr_idx "$p" || continue
		pr_pct "${X_CPU[PI]}"
		pr_kb "${X_RSS[PI]}"
		printf '  %7s  %-10.10s %7s %8s  %s\n' "$p" "${X_USER[PI]}" "$PCT" "$KBX" "${X_ARGS[PI]:0:90}"
	done
}

pr_sysview() {
	printf 'SYSTEM\n\n'
	if pr_wbk; then
		wcmd systeminfo.exe 2>/dev/null | tr -d '\r'
	elif [[ -r /proc/meminfo ]]; then
		cat /proc/loadavg 2>/dev/null
		printf '\n'
		head -n 20 /proc/meminfo
		command -v uptime >/dev/null 2>&1 && uptime
		[[ -r /proc/pressure/cpu ]] && printf '\nPressure (/proc/pressure):\n' && grep -s '' /proc/pressure/cpu /proc/pressure/memory /proc/pressure/io
	else
		uptime 2>/dev/null
		vm_stat 2>/dev/null
		sysctl vm.swapusage 2>/dev/null
	fi
}

do_follow() { # f : show only the selection and its descendants
	need_bk || return
	((SHEET <= 1)) || {
		not_here f "follow works on top and tree"
		return
	}
	if [[ -n $FOLLOW ]]; then
		FOLLOW=""
		pr_follow_set
		pr_tree
		build_list
		toast "showing every process" ""
		return
	fi
	sel_gi || return
	FOLLOW=${X_PID[GI]}
	pr_follow_set
	pr_tree
	SEL=0
	OFF=0
	build_list
	toast "following ${X_COMM[GI]} ($FOLLOW) and its children — f again for all" "$GR"
}

do_sort() { # S
	case $SHEET in
	0)
		case $SORT_T in c) SORT_T=m ;; m) if [[ $BK == linux || $BK == win ]]; then SORT_T=i; else SORT_T=p; fi ;;
		i) if [[ $BK == linux ]]; then SORT_T=w; else SORT_T=f; fi ;; w) SORT_T=f ;; f) SORT_T=p ;; p) SORT_T=n ;; n) SORT_T=t ;; *) SORT_T=c ;; esac
		pr_sort_word "$SORT_T"
		;;
	2)
		case $SORT_A in c) SORT_A=m ;; m) SORT_A=n ;; n) SORT_A=k ;; *) SORT_A=c ;; esac
		pr_sort_word "$SORT_A"
		;;
	*)
		not_here S "sorting works on top and apps"
		return
		;;
	esac
	SEL=0
	OFF=0
	SORT_C[SHEET]=0 # instead of a column sort (=)
	[[ $SHEET == 0 && $SORT_T == [iwf] && -z $JOB ]] && start_scan "" quick
	build_list
	toast "sorted by $SW2" ""
}

do_space() { # Space : mark (top, apps) / fold (tree)
	need_bk || return
	sel_gi || return
	case $SHEET in
	0 | 2 | 5)
		item_key "$SHEET" "$GI"
		[[ -n $IK ]] || {
			not_here Space "only core dumps can be marked here"
			return
		}
		if [[ $MARKS == *" $IK "* ]]; then MARKS=${MARKS/ $IK / }; else MARKS+="$IK "; fi
		move_sel 1
		build_list
		;;
	1)
		local p=${X_PID[GI]} v="_PC_${X_PID[GI]}"
		if [[ $COLL == *" $p "* ]]; then
			COLL=${COLL/ $p / }
		elif [[ -n ${!v:-} ]]; then
			COLL+="$p "
		else
			toast "no children to fold" ""
			return
		fi
		pr_tree
		build_list
		;;
	*) not_here Space "marks work on top, apps and crashes" ;;
	esac
}

do_all() { # a : mark all shown / none (top, apps); unfold all (tree)
	need_bk || return
	local k all=1
	case $SHEET in
	0 | 2 | 5)
		for ((k = 0; k < COUNT; k++)); do
			item_key "$SHEET" "${F_IDX[$k]}"
			[[ -z $IK || $MARKS == *" $IK "* ]] || {
				all=0
				break
			}
		done
		if ((all)); then
			MARKS=" "
		else
			for ((k = 0; k < COUNT; k++)); do
				item_key "$SHEET" "${F_IDX[$k]}"
				[[ -z $IK || $MARKS == *" $IK "* ]] || MARKS+="$IK "
			done
		fi
		build_list
		;;
	1)
		COLL=" "
		pr_tree
		build_list
		toast "tree unfolded" ""
		;;
	*) not_here a "marks work on top, apps and crashes" ;;
	esac
}

do_mine() { # m
	MINE=$((! MINE))
	SEL=0
	OFF=0
	build_list
	if ((MINE)); then toast "only processes of ${ME:-you}" ""; else toast "every user's processes" ""; fi
}

do_kernel() { # p
	SHOW_K=$((! SHOW_K))
	pr_tree
	build_list
	if pr_wbk; then
		if ((SHOW_K)); then toast "showing the idle process" ""; else toast "idle process hidden" ""; fi
	elif ((SHOW_K)); then toast "showing kernel threads" ""; else toast "kernel threads hidden" ""; fi
}

do_past() { # w : the metrics tool kept the busiest programs of every sample
	local at m="$SCRIPT_DIR/../metrics/run.sh"
	if [[ ! -r $m ]]; then
		toast "the metrics tool is not here: it records what runs" "$YE"
		return
	fi
	term_open "What was running"
	ask at "  At (03:12, yesterday 03:12, 2026-12-29 03:12, -2h): "
	[[ -n $at ]] && page bash "$m" --top "$at"
	term_close
}

do_auto() { # A : off / 2 / 5 / 10 s
	case $AUTO in 0) AUTO=2 ;; 2) AUTO=5 ;; 5) AUTO=10 ;; *) AUTO=0 ;; esac
	if ((AUTO > 0)); then toast "auto-refresh every ${AUTO}s" ""; else toast "auto-refresh off — r refreshes" ""; fi
}

do_menu() { # Enter on a process : what it is, then one action
	local a i=$GI
	term_open "Process — ${X_COMM[i]} (pid ${X_PID[i]})"
	TGT=("$i")
	pr_print_targets
	if pr_wbk; then
		printf '  %sk%s kill   %sT%s kill tree   %sn%s priority   %sc%s CPUs   %sh%s threads   %sv%s view   %sEnter%s back\n\n' \
			"$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R"
	elif [[ ${X_ST[i]} == Z* ]]; then
		zombie_body "$i"
		return
	else
		printf '  %sk%s kill   %sx%s signal   %st%s pause/resume   %sn%s nice   %sT%s kill tree\n' \
			"$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R"
		printf '  %sc%s CPUs   %si%s i/o priority   %sh%s threads   %sd%s trace   %sv%s view   %sEnter%s back\n\n' \
			"$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R"
	fi
	ask a "  Action: "
	case $a in
	k | K) kill_body ;;
	x | X) if pr_wbk; then term_close; else signal_body; fi ;;
	t)
		if pr_wbk; then
			term_close "pausing is not available on Windows" "$YE"
			return
		fi
		pr_pause_sig
		pr_check || {
			term_close "nothing to change" "$YE"
			return
		}
		if [[ $PSIG == STOP ]] && ! pr_go "Pause"; then
			term_close "pause cancelled"
			return
		fi
		if pr_send "$PSIG" "${TGT[@]}"; then term_close "✔ $PSIG sent" "$GR"; else term_close "✖ $PSIG failed" "$RE"; fi
		;;
	n | N) nice_body ;;
	T) tree_body "$i" ;;
	c | C) cpus_body ;;
	i | I) ionice_body ;;
	d | D) trace_body "$i" ;;
	h | H)
		page pr_threads "$i"
		term_close
		;;
	v | V)
		page pr_view "$i"
		term_close
		;;
	*) term_close ;;
	esac
}

activate() { # Enter / o / second click
	case $BK in pending | none)
		start_scan "refreshed"
		return
		;;
	esac
	sel_gi || {
		start_scan "refreshed"
		return
	}
	case $SHEET in
	0 | 1)
		action_busy && return
		do_menu
		;;
	2)
		pr_short "${A_NAME[GI]}"
		QUERY=${A_NAME[GI]}
		MARKS=" "
		SHEET_JUMP=0
		toast "processes of $SN — Esc clears the search" ""
		;;
	3)
		case $GI in
		0 | 6)
			SORT_T=c SORT_C[0]=0
			SHEET_JUMP=0
			;;
		1 | 7)
			SORT_T=m SORT_C[0]=0
			SHEET_JUMP=0
			;;
		5) SHEET_JUMP=0 ;;
		*) do_view ;;
		esac
		;;
	4 | 5) do_view ;;
	6) if ((GI == ROW_X)); then do_schedule; else do_rule "$GI"; fi ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) && case "$EV" in
	KEY:K) do_kill ;;
	KEY:x) do_signal ;;
	KEY:t) do_pause ;;
	KEY:N) do_nice ;;
	KEY:C) do_on_proc C "Processors" cpus_body ;;
	KEY:I) do_on_proc I "I/O priority" ionice_body ;;
	KEY:D) do_one D "Trace" trace_body ;;
	KEY:H) do_one H "Threads" threads_body ;;
	KEY:i) do_rule "" ;;
	KEY:e) do_rule_edit ;;
	KEY:E) do_rule_file ;;
	KEY:d) do_delete ;;
	KEY:c) do_clean_dumps ;;
	KEY:T) do_tree ;;
	KEY:v) do_view ;;
	KEY:f) do_follow ;;
	KEY:S) do_sort ;;
	KEY:m) do_mine ;;
	KEY:p) do_kernel ;;
	KEY:w) do_past ;;
	KEY:A) do_auto ;;
	KEY:O) sheet_jump "opens docker for a process that runs in a container" ;;
	"KEY: ") do_space ;;
	KEY:a) do_all ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed" full
		}
		;;
	esac
	if [[ -n $SHEET_JUMP ]]; then
		local q=$QUERY
		set_sheet "$SHEET_JUMP"
		SHEET_JUMP=""
		QUERY=$q
		SEL=0
		OFF=0
		build_list
	fi
	# The cgroups are read only while their sheet is open.
	((SHEET == 4 && G_LOADED == 0)) && [[ $BK == linux && -z $JOB ]] && start_scan "" quick
	return 0
}

# --- Memory kills, files, i/o, pressure, groups: helpers for lists and details ---
pr_ext() { # idx -> E_SW E_FD E_LIM E_RR E_WR E_RB E_WB E_CP ("" = not known) ; 1 when nothing is known
	local v="_XT_${X_PID[$1]}" IFS='|'
	local -a f=()
	v=${!v:-}
	# shellcheck disable=SC2206 # digits, commas and dashes only
	[[ -n $v ]] && f=($v)
	E_SW=${f[0]:-} E_FD=${f[1]:-} E_LIM=${f[2]:-} E_RR=${f[3]:-} E_WR=${f[4]:-} E_RB=${f[5]:-} E_WB=${f[6]:-} E_CP=${f[7]:-}
	[[ -n $v ]]
}

pr_oom_n() { # process name -> OOMN, how often the kernel killed one of that name ("" = never)
	OOMN=""
	[[ -n $OVARS ]] || return 0
	pr_safe "$1"
	local v="_ON_$SK"
	OOMN=${!v:-}
}

pr_ago() { # epoch -> AGO ("2h 5m", "-" when unknown)
	AGO="-"
	[[ $1 =~ ^[0-9]+$ ]] && (($1 > 0)) || return 0
	pr_dur $((SY_NOW - $1))
	AGO=$DUR
}

pr_cgname() { # cgroup path -> CGN, its last part; a container by its name
	local p=${1%/} v
	CGN=${p##*/}
	if [[ -z $CGN ]]; then
		CGN="(all of it)"
	elif [[ $CGN =~ ([0-9a-f]{64}) ]]; then
		CGN=${BASH_REMATCH[1]:0:12}
		v="_PD_$CGN"
		CGN=${!v:-$CGN}
	fi
}

pr_psi() { # row 8-10 -> PS10 PS60 PS300 PSF60 PSF300 (tenths of a %), PSN, PSW / PSC (amber, coral) ; 1 = not known here
	local v IFS='|'
	local -a f
	case $1 in
	8) PSN=cpu PSW=500 PSC=800 v=$PSI_cpu ;;
	9) PSN=memory PSW=100 PSC=300 v=$PSI_memory ;;
	*) PSN=io PSW=400 PSC=700 v=$PSI_io ;;
	esac
	[[ -n $v ]] || return 1
	# shellcheck disable=SC2206
	f=($v)
	PS10=${f[0]:-0} PS60=${f[1]:-0} PS300=${f[2]:-0} PSF60=${f[3]:-} PSF300=${f[4]:-}
}

pr_parent() { # idx -> PAR (the parent's index, "" when it is not in the table), PARW (in words)
	PAR="" PARW="parent ${X_PPID[$1]}"
	pr_idx "${X_PPID[$1]}" || return 0
	PAR=$PI
	pr_short "${X_COMM[PI]}"
	PARW="$SN (pid ${X_PID[PI]})"
}

pr_cg_empty() { # -> EMSG for the groups sheet
	if [[ $BK != linux ]]; then
		EMSG="control groups exist on Linux only"
	elif ((! G_LOADED)); then
		EMSG="reading the control groups…"
	else EMSG="no control groups can be read here"; fi
}

pr_crash_id() { # row -> SK2
	if (($1 == ROW_X || $1 == ROW_W)); then
		SK2=$1
	elif (($1 >= CO_AT)); then
		SK2=${CO_F[$1 - CO_AT]:-}
	else SK2="${O_PID[$1]:-}.${O_NM[$1]:-}"; fi
}

pr_list_groups() {
	local i c st ax p
	for ((i = 0; i < ${#G_PATH[@]}; i++)); do
		pr_cgname "${G_PATH[i]}"
		st="-" ax="-" c=d p=0
		[[ -n ${G_MEM[i]} ]] && kb_human "${G_MEM[i]}" && st=$KBH
		if [[ -n ${G_MAX[i]} ]]; then
			kb_human "${G_MAX[i]}"
			ax=$KBH
			((G_MAX[i] > 0)) && p=$((${G_MEM[i]:-0} * 100 / G_MAX[i]))
		fi
		((p >= 90 || ${G_OOM[i]:-0} > 0)) && c=y
		add_row "$i" "$CGN" "$st" "$c" "$ax" "$CGN ${G_PATH[i]}"
	done
}

pr_list_crashes() {
	local i c
	# Above the groups, which hold kills and dumps only.
	[[ $O_SRC == denied ]] && add_row "$ROW_X" "kernel log" "needs root" y "" "kernel log"
	[[ -n $CO_WHERE ]] && add_row "$ROW_W" "where dumps go" "$CO_WHERE" d "" "where dumps go $CO_WHERE"
	add_head "killed for memory"
	for ((i = 0; i < ${#O_T[@]}; i++)); do
		pr_ago "${O_T[i]}"
		c=y
		((SY_NOW - O_T[i] < 86400)) && c=r
		kb_human "${O_KB[i]}"
		add_row "$i" "${O_NM[i]} (${O_PID[i]})" "$AGO" "$c" "$KBH" "${O_NM[i]} ${O_PID[i]} ${O_CG[i]}"
	done
	add_head_end
	add_head "core dumps"
	for ((i = 0; i < ${#CO_T[@]}; i++)); do
		pr_ago "${CO_T[i]}"
		c=d
		pr_dump_open "$i" && c=y
		((SY_NOW - CO_T[i] < 86400)) && c=r
		kb_human $(((CO_SZ[i] + 1023) / 1024))
		add_row $((CO_AT + i)) "${CO_NM[i]}${CO_PID[i]:+ (${CO_PID[i]})}" "$AGO" "$c" "$KBH" "${CO_NM[i]} ${CO_PID[i]} ${CO_F[i]}"
	done
	add_head_end
}

pr_dump_open() { # dump : 0 when every account on this machine can read it
	pr_wbk && return 1
	[[ $BK != win* && ${CO_MODE[$1]} =~ [4567]$ ]] # Git Bash makes the mode up
}

pr_det_ext() { # idx : files, i/o, swap, processors and memory kills of a process
	local p t
	if pr_ext "$1"; then
		if [[ -n $E_FD && -n $E_LIM ]] && ((E_LIM > 0)); then
			p=$((E_FD * 100 / E_LIM))
			det_meter_row files "$p" "$E_FD of $E_LIM"
		elif [[ -n $E_FD ]]; then
			if pr_wbk; then det_field handles "$E_FD"; else det_field files "$E_FD"; fi
		fi
		if [[ -n $E_RR$E_WR ]]; then
			kb_human "${E_RR:-0}"
			t="$KBH/s read"
			kb_human "${E_WR:-0}"
			det_field "i/o" "$t · $KBH/s written"
			kb_human $((${E_RB:-0} / 1024))
			t="$KBH read"
			kb_human $((${E_WB:-0} / 1024))
			det_field total "$t · $KBH written"
		elif [[ $BK == linux && ${EUID:-1} != 0 && ${X_USER[$1]} != "$ME" ]]; then
			det_field files "and i/o: only root may read them"
		fi
		if ((E_SW > 0)); then
			kb_human "$E_SW"
			det_field swap "$KBH"
		fi
		# Only when it may not use every processor.
		[[ -n $E_CP && $E_CP != "0-$((SY_NCPU - 1))" && $E_CP != 0 ]] && det_field cpus "$E_CP of $SY_NCPU"
	fi
	pr_oom_n "${X_COMM[$1]}"
	[[ -n $OOMN ]] && det_field oom "one of this name was killed for memory $OOMN time(s)"
	return 0
}

pr_det_zombies() { # who does not collect its children
	local i n=0 lst=""
	for ((i = 0; i < ${#X_PID[@]}; i++)); do
		[[ ${X_ST[i]} == Z* ]] || continue
		pr_parent "$i"
		lst+="${lst:+;}${X_COMM[i]//;/,} ${X_PID[i]} < $PARW"
		n=$((n + 1))
		((n >= 40)) && break
	done
	((n)) && det_list zombies "$lst" ";"
	return 0
}

pr_det_psi() { # row
	local h=H_PCPU
	pr_psi "$1" || return 0
	case $PSN in memory) h=H_PMEM ;; io) h=H_PIO ;; esac
	pr_pct "$PS10"
	det_spark_row history "$h" "$PCT" 100
	pr_pct "$PS60"
	det_ruler_row "1 min" $((PS60 / 10)) $((PSW / 10)) $((PSC / 10)) 100 "$PCT"
	pr_pct "$PS300"
	det_field "5 min" "$PCT"
	if [[ -n $PSF60 && $PSN != cpu ]]; then
		pr_pct "$PSF60"
		det_field stalled "everything for $PCT of the last minute"
	fi
	case $PSN in
	cpu) dl_wrap "$TX" "How much of the time something that could run was waiting for a processor." ;;
	memory) dl_wrap "$TX" "How much of the time something waited for memory: pages being freed or read back. It rises before the kernel starts to kill." ;;
	io) dl_wrap "$TX" "How much of the time something waited for a disk." ;;
	esac
}

pr_det_group() { # group
	local i=$1 t p=0
	pr_cgname "${G_PATH[i]}"
	det_head "$CGN"
	if ((${G_OOM[i]:-0} > 0)); then det_state r "the kernel killed ${G_OOM[i]} here for memory"; else det_state d "${G_PIDS[i]:-?} tasks"; fi
	det_sub "memory"
	if [[ -n ${G_MEM[i]} ]]; then
		kb_human "${G_MEM[i]}"
		t=$KBH
		if [[ -n ${G_MAX[i]} ]] && ((G_MAX[i] > 0)); then
			p=$((G_MEM[i] * 100 / G_MAX[i]))
			kb_human "${G_MAX[i]}"
			det_meter_row used "$p" "$t of $KBH"
		else
			det_field used "$t"
			det_field limit "none"
		fi
	fi
	if [[ -n ${G_PEAK[i]} ]]; then
		kb_human "${G_PEAK[i]}"
		det_field peak "$KBH"
	fi
	det_sub "cpu"
	if [[ -n ${G_CPU[i]} ]]; then
		pr_pct "${G_CPU[i]}"
		if [[ -n ${G_QUO[i]} ]] && ((G_QUO[i] > 0)); then
			t=$PCT
			p=$((G_CPU[i] * 100 / G_QUO[i]))
			pr_pct "${G_QUO[i]}"
			det_meter_row used "$p" "$t of $PCT"
		else det_field used "$PCT"; fi
	else det_field used "measured at the next refresh"; fi
	[[ -n ${G_QUO[i]} ]] || det_field limit "none"
	det_sub "group"
	det_field tasks "${G_PIDS[i]:--}"
	det_long path "${G_PATH[i]}" 4
	dl_wrap "$DI" "Used memory counts the file cache, which the kernel gives back when it is needed: a group at its limit is not in trouble until something in it is killed."
	cta_mark
	dl_cta d "cgroup v$G_VER" "its processes"
	dl_keys "A|auto" "r|refresh"
}

pr_det_crash() { # row
	local i=$1 n
	if ((i == ROW_X)); then
		det_head "kernel log"
		dl_wrap "$TX" "The kernel writes there which process it killed when memory ran out. This system lets only root read it."
		cta_mark
		dl_cta y "needs root" "read it with sudo"
		return
	fi
	if ((i == ROW_W)); then
		det_head "core dumps"
		det_state d "$CO_WHERE"
		dl_wrap "$TX" "$CO_NOTE."
		dl_wrap "$DI" "A core dump is the memory of a crashed program, with the passwords and keys that were in it. Delete those nobody needs."
		cta_mark
		dl_keys "c|delete old ones" "r|refresh"
		return
	fi
	if ((i < CO_AT)); then
		det_head "${O_NM[i]}"
		pr_ago "${O_T[i]}"
		det_state r "killed $AGO ago · pid ${O_PID[i]}"
		kb_human "${O_KB[i]}"
		det_field memory "$KBH when it was killed"
		if [[ ${O_SC[i]} == machine ]]; then
			det_field reason "the machine ran out of memory"
		else det_field reason "its group reached its limit"; fi
		if [[ -n ${O_CG[i]} ]]; then
			pr_cgname "${O_CG[i]}"
			det_field group "$CGN"
			det_long path "${O_CG[i]}" 3
		fi
		[[ -n ${O_LIM[i]} && ${O_LIM[i]} != "${O_CG[i]}" ]] && det_long "limit of" "${O_LIM[i]}" 3
		pr_oom_n "${O_NM[i]}"
		det_field kills "$OOMN of this name"
		if [[ $O_SRC == journal ]]; then det_field source "journal, 30 days"; else det_field source "dmesg, since boot"; fi
		cta_mark
		dl_cta r "killed" "what the kernel wrote"
		return
	fi
	n=$((i - CO_AT))
	det_head "${CO_NM[n]}"
	pr_ago "${CO_T[n]}"
	det_state d "crashed $AGO ago${CO_PID[n]:+ · pid ${CO_PID[n]}}"
	kb_human $(((CO_SZ[n] + 1023) / 1024))
	det_field size "$KBH"
	det_field mode "${CO_MODE[n]}"
	det_field owner "uid ${CO_UID[n]}"
	det_long file "${CO_F[n]}" 4
	pr_dump_open "$n" && dl_wrap "$YE" "Every account on this machine can read this file, and a dump can hold passwords and keys."
	cta_mark
	dl_cta d "core dump" "view"
	dl_keys "Space|mark" "d|delete" "c|delete old ones"
}

# --- Watch rules ---------------------------------------------------------------
# watch.conf: kind|name|limit|minutes. kind: run (at least limit processes), cpu
# (all of that name together stay under limit % of one core), mem (… MB). A rule
# counts as broken after that many minutes. name: a process name, or ~text that
# stands in the command line.
pr_rule_ok() { # kind name limit minutes ; 1 + RERR
	RERR=""
	case $1 in run | cpu | mem) ;; *) RERR="the kind is run, cpu or mem" ;; esac
	[[ -n $2 && $2 != "~" && ${#2} -le 80 && $2 != *[[:cntrl:]\|]* && $2 != \#* ]] || RERR="a process name, or ~text from its command line"
	[[ $3 =~ ^[1-9][0-9]{0,7}$ ]] || RERR="the limit is a whole number above 0"
	[[ $4 =~ ^(0|[1-9][0-9]{0,3})$ ]] && (($4 <= 1440)) || RERR="minutes: 0 to 1440"
	[[ -z $RERR ]]
}

pr_rules_load() {
	local l k n m x ts since last i now
	RU_KIND=() RU_NAME=() RU_LIM=() RU_MIN=() RU_V=() RU_ST=() RU_SINCE=() RU_LAST=()
	RU_HEAD="" RU_BAD=0 RU_SUM=""
	[[ -r $WATCH_FILE ]] || return 0
	RU_SUM=$(cksum <"$WATCH_FILE" 2>/dev/null)
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		case $l in "") continue ;; \#*)
			((${#RU_KIND[@]})) || RU_HEAD+="$l"$'\n'
			continue
			;;
		esac
		IFS='|' read -r k n m x <<<"$l"
		if ! pr_rule_ok "$k" "$n" "$m" "${x:-0}"; then
			RU_BAD=$((RU_BAD + 1))
			continue
		fi
		RU_KIND+=("$k") RU_NAME+=("$n") RU_LIM+=("$m") RU_MIN+=("${x:-0}")
		RU_V+=("") RU_ST+=("") RU_SINCE+=("") RU_LAST+=("")
	done <"$WATCH_FILE"
	# Since when a rule is broken, as the last --check left it.
	[[ -r $WATCH_STATE ]] || return 0
	ut_now
	now=$UT_AT
	while IFS='|' read -r since last k n m x; do
		[[ $since =~ ^[0-9]{1,11}$ && $last =~ ^[0-9]{1,11}$ ]] && ((since <= last && last <= now)) || continue
		for ((i = 0; i < ${#RU_KIND[@]}; i++)); do
			[[ ${RU_KIND[i]}:${RU_NAME[i]}:${RU_LIM[i]}:${RU_MIN[i]} == "$k:$n:$m:$x" ]] || continue
			RU_SINCE[i]=$since RU_LAST[i]=$last
		done
	done <"$WATCH_STATE"
}

pr_rules_eval() { # after a scan -> RU_V (count, tenths of a %, KB) and RU_ST: ok | wait | bad
	local r a x p n val nc=0 hit
	((${#RU_KIND[@]})) || return 0
	pr_own_sets
	shopt -q nocasematch || nc=1
	shopt -s nocasematch
	for ((r = 0; r < ${#RU_KIND[@]}; r++)); do
		n=${RU_NAME[r]} val=0 hit=""
		if [[ $n == "~"* ]]; then
			for ((x = 0; x < ${#X_PID[@]}; x++)); do
				[[ ${X_ARGS[x]} == *"${n#\~}"* && $OWNS != *" $x "* ]] && hit+="$x "
			done
		else
			pr_short "$n"
			n=$SN
			for ((a = 0; a < ${#A_NAME[@]}; a++)); do
				pr_short "${A_NAME[a]}"
				# Linux keeps 15 characters of a name.
				[[ $SN == "$n" ]] || { ((${#SN} == 15)) && [[ $n == "$SN"* ]]; } || continue
				for p in ${A_PIDS[a]}; do pr_idx "$p" && hit+="$PI "; done
			done
		fi
		for x in $hit; do
			[[ ${X_ST[x]} == Z* ]] && continue
			case ${RU_KIND[r]} in
			run) val=$((val + 1)) ;;
			cpu) val=$((val + X_CPU[x])) ;;
			*) val=$((val + X_RSS[x])) ;;
			esac
		done
		RU_V[r]=$val
		case ${RU_KIND[r]} in
		run) ((val < RU_LIM[r])) ;;
		cpu) ((val > RU_LIM[r] * 10)) ;;
		*) ((val > RU_LIM[r] * 1024)) ;;
		esac && p=bad || p=ok
		if [[ $p == ok ]]; then
			RU_ST[r]=ok RU_SINCE[r]="" RU_LAST[r]=""
			continue
		fi
		# Nobody looked for long: it is not known that it stayed broken.
		[[ -n ${RU_LAST[r]} ]] && ((SY_NOW - RU_LAST[r] > RU_MIN[r] * 60 + 3600)) && RU_SINCE[r]=""
		[[ -n ${RU_SINCE[r]} ]] || RU_SINCE[r]=$SY_NOW
		RU_LAST[r]=$SY_NOW
		RU_ST[r]=bad
		((SY_NOW - RU_SINCE[r] < RU_MIN[r] * 60)) && RU_ST[r]=wait
	done
	((nc)) && shopt -u nocasematch
	return 0
}

scan_rules_keep() { # since when each rule is broken, for the next --check
	local i
	{
		for ((i = 0; i < ${#RU_KIND[@]}; i++)); do
			[[ -n ${RU_SINCE[i]} ]] && printf '%s|%s|%s|%s|%s|%s\n' "${RU_SINCE[i]}" "${RU_LAST[i]}" "${RU_KIND[i]}" "${RU_NAME[i]}" "${RU_LIM[i]}" "${RU_MIN[i]}"
		done
		:
	} >"$WATCH_STATE.tmp.$$" 2>/dev/null && mv -f -- "$WATCH_STATE.tmp.$$" "$WATCH_STATE" 2>/dev/null
}

pr_rule_words() { # rule -> RW (what it asks) and RNOW (what is)
	local m=""
	((RU_MIN[$1] > 0)) && m=", ${RU_MIN[$1]} min allowed"
	case ${RU_KIND[$1]} in
	run)
		RW="must run"
		((RU_LIM[$1] > 1)) && RW="at least ${RU_LIM[$1]} must run"
		RNOW="${RU_V[$1]:-?} up"
		;;
	cpu)
		RW="under ${RU_LIM[$1]}% CPU"
		pr_pct "${RU_V[$1]:-0}"
		RNOW=$PCT
		;;
	*)
		kb_human $((RU_LIM[$1] * 1024))
		RW="under $KBH memory"
		kb_human "${RU_V[$1]:-0}"
		RNOW=$KBH
		;;
	esac
	RW+=$m
}

pr_list_rules() {
	local i st c
	for ((i = 0; i < ${#RU_KIND[@]}; i++)); do
		pr_rule_words "$i"
		case ${RU_ST[i]} in
		ok) st=ok c=g ;;
		wait) st=waiting c=y ;;
		bad)
			c=r st=over
			[[ ${RU_KIND[i]} == run ]] && st=down
			;;
		*) st="…" c=d ;;
		esac
		add_row "$i" "${RU_NAME[i]}" "$st" "$c" "$RNOW" "${RU_NAME[i]} $RW $st"
	done
	st=${RU_SCHED:-…} c=d
	[[ $st == on ]] && c=g
	[[ $st == na ]] && st="none here"
	add_row "$ROW_X" "check on a schedule" "$st" "$c" "${RU_EVERY:+${RU_EVERY} min}" "check on a schedule"
}

pr_det_rule() { # rule, or the schedule
	local i=$1
	if ((i == ROW_X)); then
		det_head "schedule"
		case $RU_SCHED in
		on) det_state g "on${RU_EVERY:+, every $RU_EVERY min}${RU_CH:+ · to $RU_CH}" ;;
		off) det_state d "off" ;;
		*) det_state d "no scheduler here (no crontab, no Task Scheduler)" ;;
		esac
		dl_wrap "$TX" "Checks the rules while this screen is closed and sends a message when one is broken. The channel comes from ./cli.sh notify."
		((RU_BAD)) && dl_wrap "$YE" "$RU_BAD line(s) of watch.conf cannot be read: E opens the file."
		cta_mark
		dl_cta d "schedule" "on / off"
		dl_keys "i|new rule" "E|edit watch.conf"
		return
	fi
	pr_rule_words "$i"
	det_head "${RU_NAME[i]}"
	case ${RU_ST[i]} in
	ok) det_state g "fine" ;;
	wait) det_state y "broken, not for long enough yet" ;;
	bad) det_state r "broken" ;;
	*) det_state d "not looked yet" ;;
	esac
	det_field rule "$RW"
	det_field now "$RNOW"
	if [[ -n ${RU_SINCE[i]} ]]; then
		pr_dur $((SY_NOW - RU_SINCE[i]))
		det_field since "$DUR"
	fi
	if [[ ${RU_NAME[i]} == "~"* ]]; then
		dl_wrap "$DI" "Looks for this text in the command line of every process."
	else dl_wrap "$DI" "All processes of this name together."; fi
	cta_mark
	dl_keys "e|edit" "d|delete" "i|new rule" "t|schedule"
}

pr_rules_write() { # text for the gate : the rules in memory -> watch.conf ; 1 = refused
	local i now=""
	gate "$1" || return 1
	[[ -r $WATCH_FILE ]] && now=$(cksum <"$WATCH_FILE" 2>/dev/null)
	if [[ $now != "$RU_SUM" ]]; then
		say "${YE}$WATCH_FILE was changed by something else in the meantime: nothing was written.${R}"
		return 1
	fi
	[[ -n $RU_HEAD ]] || RU_HEAD="# kind|name|limit|minutes   kind: run (at least that many), cpu (% of one core), mem (MB)
"
	{
		printf '%s' "$RU_HEAD"
		for ((i = 0; i < ${#RU_KIND[@]}; i++)); do
			[[ -n ${RU_KIND[i]} ]] && printf '%s|%s|%s|%s\n' "${RU_KIND[i]}" "${RU_NAME[i]}" "${RU_LIM[i]}" "${RU_MIN[i]}"
		done
		:
	} >"$WATCH_FILE.tmp.$$" && mv -f -- "$WATCH_FILE.tmp.$$" "$WATCH_FILE"
}

RUK=("must run" "CPU stays under" "memory stays under")
rule_form_ok() { # the form's check
	case $f_kind in "${RUK[0]}") RF=run ;; "${RUK[1]}") RF=cpu ;; *) RF=mem ;; esac
	pr_rule_ok "$RF" "$f_name" "$f_lim" "$f_min" && return 0
	case $RERR in the\ limit*) form_bad f_lim "$RERR" ;; minutes*) form_bad f_min "$RERR" ;; *) form_bad f_name "$RERR" ;; esac
	return 1
}

do_rule() { # rule index, "" = a new one
	local i=$1 f_kind f_name="" f_lim=1 f_min=0 RF="" t="New watch rule" v=""
	((SHEET == 6)) || {
		not_here i "rules are on sheet 7"
		return
	}
	action_busy && return
	f_kind=${RUK[0]}
	if [[ -n $i ]]; then
		case ${RU_KIND[i]} in cpu) f_kind=${RUK[1]} ;; mem) f_kind=${RUK[2]} ;; esac
		f_name=${RU_NAME[i]} f_lim=${RU_LIM[i]} f_min=${RU_MIN[i]} t="Edit a watch rule"
	fi
	((RU_BAD)) && {
		toast "$RU_BAD line(s) of watch.conf cannot be read: E first, or they would be lost" "$YE"
		return
	}
	term_open "$t"
	form_new
	form_add f_name process text "$f_name" "its name, or ~text from its command line"
	form_add f_kind rule pick "$f_kind" "" "${RUK[0]}|${RUK[1]}|${RUK[2]}"
	form_add f_lim limit text "$f_lim" "at least N processes · % of one core · MB"
	form_add f_min "for minutes" text "$f_min" "0 = report it at once"
	form_note "CPU and memory are those of all processes of that name together."
	form_run Save rule_form_ok || {
		term_close "unchanged"
		return
	}
	if [[ -n $i ]]; then
		RU_KIND[i]=$RF RU_NAME[i]=$f_name RU_LIM[i]=$f_lim RU_MIN[i]=$f_min
	else RU_KIND+=("$RF") RU_NAME+=("$f_name") RU_LIM+=("$f_lim") RU_MIN+=("$f_min"); fi
	pr_rules_write "write $RF|$f_name|$f_lim|$f_min to $WATCH_FILE" && v=ok
	pr_rules_load
	if [[ -n $v ]]; then term_close "✔ saved" "$GR"; else term_close "not saved" "$YE"; fi
}

do_rule_edit() { # e
	((SHEET == 6)) && sel_gi || {
		not_here e "select a rule"
		return
	}
	if ((GI == ROW_X)); then do_schedule; else do_rule "$GI"; fi
}

do_rule_file() { # E
	((SHEET == 6)) || {
		not_here E "E opens watch.conf on the rules sheet"
		return
	}
	action_busy && return
	term_open "Edit watch.conf"
	[[ -e $WATCH_FILE ]] || pr_rules_write "create $WATCH_FILE" || {
		term_close "unchanged"
		return
	}
	edit_file "$WATCH_FILE"
	pr_rules_load
	if ((RU_BAD)); then term_close "$RU_BAD line(s) cannot be read" "$YE"; else term_close "${#RU_KIND[@]} rules" "$GR"; fi
}

do_rule_del() {
	local i=$GI v=""
	action_busy && return
	((RU_BAD)) && {
		toast "$RU_BAD line(s) of watch.conf cannot be read: E first, or they would be lost" "$YE"
		return
	}
	pr_rule_words "$i"
	term_open "Delete a watch rule"
	say "${RU_NAME[i]}: $RW"
	confirm_yes "  Delete this rule? [y/N] " || {
		term_close "kept"
		return
	}
	v="delete ${RU_KIND[i]}|${RU_NAME[i]} from $WATCH_FILE"
	RU_KIND[i]=""
	if pr_rules_write "$v"; then v=ok; else v=""; fi
	pr_rules_load
	if [[ -n $v ]]; then term_close "✔ deleted" "$GR"; else term_close "kept" "$YE"; fi
}

pr_channels() { # -> CHL ("a|b") ; 1 = none
	local root="$SCRIPT_DIR/../.." IFS='|'
	CHL=""
	# shellcheck source=../../lib/notify.sh
	[[ -r $root/lib/notify.sh ]] && . "$root/lib/notify.sh"
	[[ -n ${_NOTIFY_LIB_LOADED:-} ]] || return 1
	nt_init "$root"
	nt_load || {
		say "${YE}$NT_ERR${R}"
		return 1
	}
	CHL="${NT_NAME[*]:-}"
	[[ -n $CHL ]]
}

do_schedule() { # t on the rules sheet : --check rules from crontab / Task Scheduler
	local n ch CHL=""
	action_busy && return
	if ! declare -F sc_backend >/dev/null; then
		toast "scheduling needs lib/sched.sh: start this from the toolbox" "$YE"
		return
	fi
	sc_state "$PR_TAG"
	RU_SCHED=$SC_ST
	sc_where "$PR_TAG"
	term_open "Check the rules on a schedule"
	if [[ $SC_ST == on ]]; then
		say "It runs from $SC_WHERE."
		confirm_yes "  Switch it off? [y/N] " || {
			term_close "unchanged"
			return
		}
		if run_shown sc_remove "$PR_TAG"; then
			[[ -n $GATE ]] || RU_SCHED=off RU_EVERY="" RU_CH=""
			term_close "the schedule is off" "$GR"
		else term_close "it is still on" "$RE"; fi
		return
	fi
	if [[ $SC_BE == none ]]; then
		say "No crontab and no Task Scheduler here. Run this from what you have:"
		say "  $SCRIPT_DIR/run.sh --check rules --quiet --notify CHANNEL"
		term_close "no scheduler" "$YE"
		return
	fi
	if ((${#RU_KIND[@]} == 0)); then
		term_close "there is no rule yet: i adds one" "$YE"
		return
	fi
	if ! pr_channels; then
		say "There is no channel to send a message to. Add one first:"
		say "  ./cli.sh notify add"
		term_close "no channel" "$YE"
		return
	fi
	n=5 ch=${CHL%%|*}
	form_new
	form_add n "every" pick 5 "minutes" "1|2|5|10|15|30"
	form_add ch "send to" pick "$ch" "a channel of ./cli.sh notify" "$CHL"
	form_note "It runs $SCRIPT_DIR/run.sh --check rules from $SC_WHERE. A broken rule is sent again after the quiet= time of the channel."
	form_run Next || {
		term_close "unchanged"
		return
	}
	confirm_yes "  Check every $n min and tell $ch? [y/N] " || {
		term_close "unchanged"
		return
	}
	if sched_on "$n" "$ch"; then
		[[ -n $GATE ]] || RU_SCHED=on RU_EVERY=$n RU_CH=$ch
		term_close "checked every $n min" "$GR"
	else term_close "nothing was switched on" "$RE"; fi
}

sched_on() { # minutes channel
	local cron="*/$1 * * * *" self="$SCRIPT_DIR/run.sh"
	(($1 == 1)) && cron="* * * * *"
	sc_cmd "$self" --check rules --quiet --notify "$2"
	if [[ $SC_BE == crontab ]]; then
		if [[ -n ${PROC_RULES:-} ]]; then
			sc_sq "$PROC_RULES"
			SC_CRON="PROC_RULES=$SC_SQ $SC_CRON"
		fi
		if [[ $SC_CRON == *[%$'\n']* ]]; then # cron would end the command there
			say "${RE}The path of this folder has a %: cron cannot run it.${R}"
			return 1
		fi
		run_shown sc_cron_put "$PR_TAG" "$cron" "$SC_CRON >/dev/null 2>&1"
		return
	fi
	if [[ -n ${PROC_RULES:-} ]]; then
		say "${RE}Task Scheduler cannot pass PROC_RULES on: start without it.${R}"
		return 1
	fi
	SC_WIN_MAX=230 # conhost.exe goes in front: no window at every run
	gate "check the rules every $1 min" || return 1
	sc_win_tr "$SCRIPT_DIR/watch-check.tmp" "written by the proc tool for its Task Scheduler entry" "$self" --check rules --quiet --notify "$2" || return 1
	run_shown sc_win_put "$PR_TAG" "conhost.exe --headless $SC_WIN" /SC MINUTE /MO "$1"
}

# --- Crashes: what the kernel wrote, core dumps -----------------------------------
pr_oomview() { # kill : the kernel's own report of it
	local i=$1
	local -a pre=()
	((O_ROOT)) && pre=(sudo -n)
	printf 'KILLED FOR MEMORY  %s (pid %s)\n\n' "${O_NM[i]}" "${O_PID[i]}"
	pr_klog "$O_SRC" all ${pre[@]+"${pre[@]}"} 2>/dev/null | awk -v pid="${O_PID[i]}" '
		/invoked oom-killer/ { n = 0 }
		{ b[n++] = $0; if (n > 3000) n = 0 }
		index($0, "Killed process " pid " (") { out = ""; for (i = 0; i < n; i++) out = out b[i] "\n" }
		END { printf "%s", (out == "") ? "the kernel log does not hold it any more\n" : out }'
}

pr_coreview() { # dump
	local f=${CO_F[$1]}
	printf 'CORE DUMP  %s\n\n  file   %s\n  size   %s bytes\n  mode   %s, uid %s\n\n' "${CO_NM[$1]}" "$f" "${CO_SZ[$1]}" "${CO_MODE[$1]}" "${CO_UID[$1]}"
	if [[ $f == */systemd/coredump/* ]] && command -v coredumpctl >/dev/null 2>&1; then
		if [[ -r $f || -z ${SUDO:-} ]]; then
			coredumpctl --no-pager info "COREDUMP_FILENAME=$f"
		else sudo -n coredumpctl --no-pager info "COREDUMP_FILENAME=$f"; fi
	elif command -v file >/dev/null 2>&1; then
		if [[ -r $f || -z ${SUDO:-} ]]; then file -b -- "$f"; else sudo -n file -b -- "$f"; fi
	else printf 'Neither coredumpctl nor file is installed: nothing more to say.\n'; fi
}

do_crash() { # Enter / v on the crashes sheet
	action_busy && return
	local i=$GI
	if ((i == ROW_X)); then
		term_open "Kernel log"
		if [[ -z $SUDO ]]; then
			term_close "only root may read it, and sudo is missing" "$YE"
			return
		fi
		say "Reads it with sudo, now and while this screen is open. Nothing is changed."
		if sudo -v; then
			O_ROOT=1 NEXT_SCAN=full
			term_close "reading it…" "$GR"
		else term_close "no root" "$YE"; fi
	elif ((i == ROW_W)); then
		term_open "Core dumps"
		say "$CO_WHERE: $CO_NOTE."
		term_close
	elif ((i < CO_AT)); then
		term_open "Killed for memory — ${O_NM[i]}"
		page pr_oomview "$i"
		term_close
	else
		i=$((i - CO_AT))
		term_open "Core dump — ${CO_NM[i]}"
		[[ -r ${CO_F[i]} || -z ${SUDO:-} ]] || sudo -v
		page pr_coreview "$i"
		term_close
	fi
}

dumps_rm() { # dump… (open terminal) : check each again, ask, delete
	local i f st sum=0 n=0
	local -a mine=() other=()
	if stat -c %Y / >/dev/null 2>&1; then st='-c%s|%Y'; else st='-f%z|%m'; fi
	for i in "$@"; do
		f=${CO_F[i]}
		if [[ ! -f $f || -L $f || $(stat "$st" "$f" 2>/dev/null) != "${CO_SZ[i]}|${CO_T[i]}" ]]; then
			ctl_clean f "$f"
			say "${YE}skipped, it changed since the list was read: $f${R}"
			continue
		fi
		if [[ -w ${f%/*} ]] && { [[ ${EUID:-1} == 0 || ${CO_UID[i]} == "${EUID:-}" ]] || pr_wbk; }; then mine+=("$f"); else other+=("$f"); fi
		sum=$((sum + CO_SZ[i])) n=$((n + 1))
		((n <= 15)) && say "$f"
	done
	((n > 15)) && say "… and $((n - 15)) more"
	if ((n == 0)); then
		term_close "nothing to delete" "$YE"
		return
	fi
	kb_human $(((sum + 1023) / 1024))
	printf '\n'
	confirm_yes "  Delete $n core dump(s), $KBH, for good? [y/N] " || {
		term_close "kept"
		return
	}
	MARKS=" " NEXT_SCAN=full st=0
	((${#mine[@]} == 0)) || run_shown rm -f -- "${mine[@]}" || st=1
	((${#other[@]} == 0)) || run_shown as_root rm -f -- "${other[@]}" || st=1
	if ((st)); then term_close "✖ not all could be deleted" "$RE"; else term_close "✔ $n dump(s) deleted" "$GR"; fi
}

do_delete() { # d : dumps, or a rule
	local i
	local -a ix=()
	if ((SHEET == 6)) && sel_gi && ((GI != ROW_X)); then
		do_rule_del
		return
	fi
	if ((SHEET == 5)); then
		for ((i = 0; i < ${#CO_F[@]}; i++)); do
			item_key 5 $((CO_AT + i))
			[[ $MARKS == *" $IK "* ]] && ix+=("$i")
		done
		((${#ix[@]})) || { sel_gi && ((GI >= CO_AT)) && ix=($((GI - CO_AT))); }
	fi
	((${#ix[@]})) || {
		not_here d "d deletes a core dump or a rule"
		return
	}
	action_busy && return
	term_open "Delete core dumps"
	dumps_rm "${ix[@]}"
}

do_clean_dumps() { # c
	local a i
	local -a ix=()
	((SHEET == 5)) || {
		not_here c "c deletes old core dumps (sheet 6)"
		return
	}
	action_busy && return
	((${#CO_F[@]})) || {
		toast "there are no core dumps" ""
		return
	}
	term_open "Delete old core dumps"
	ask a "  Older than how many days? " 30
	if ! [[ $a =~ ^[0-9]{1,4}$ ]]; then
		term_close "unchanged"
		return
	fi
	for ((i = 0; i < ${#CO_F[@]}; i++)); do
		((SY_NOW - CO_T[i] >= 10#$a * 86400)) && ix+=("$i")
	done
	if ((${#ix[@]} == 0)); then
		term_close "none is that old" "$GR"
		return
	fi
	dumps_rm "${ix[@]}"
}

# --- Groups ------------------------------------------------------------------------
pr_cgview() { # group : its files and its processes
	local i=$1 d f p n=0
	d="$G_ROOT${G_PATH[i]}"
	((G_VER == 1)) && d="$G_ROOT/memory${G_PATH[i]}"
	d=${d%/}
	printf 'CONTROL GROUP  %s\n\n' "${G_PATH[i]}"
	for f in memory.current memory.peak memory.high memory.max memory.swap.current memory.swap.max memory.events \
		cpu.max cpu.weight pids.current pids.max io.max memory.usage_in_bytes memory.max_usage_in_bytes memory.limit_in_bytes memory.oom_control; do
		[[ -r $d/$f ]] || continue
		while IFS= read -r p; do printf '  %-28s %s\n' "$f" "$p"; done <"$d/$f"
	done 2>/dev/null
	printf '\nProcesses, also of the groups below it:\n'
	printf '  %7s  %-10s %7s %8s  %s\n' PID USER CPU MEM COMMAND
	for p in $(find "$d" -name cgroup.procs -exec cat {} + 2>/dev/null | sort -n); do
		pr_idx "$p" || continue
		pr_pct "${X_CPU[PI]}"
		pr_kb "${X_RSS[PI]}"
		printf '  %7s  %-10.10s %7s %8s  %s\n' "$p" "${X_USER[PI]}" "$PCT" "$KBX" "${X_ARGS[PI]:0:90}"
		n=$((n + 1))
	done
	((n)) || printf '  none that this table shows\n'
}

do_group() {
	action_busy && return
	pr_cgname "${G_PATH[GI]}"
	term_open "Group — $CGN"
	page pr_cgview "$GI"
	term_close
}

# --- Zombies, threads, processors, i/o priority, tracing ------------------------------
pr_is_zombie() { # pid : it is still one
	local l
	if [[ -d /proc/self ]]; then
		{ read -r l <"/proc/$1/stat"; } 2>/dev/null || return 1
		l=${l##*) }
	else l=$(ps -o state= -p "$1" 2>/dev/null); fi
	[[ $l == Z* ]]
}

zombie_body() { # idx (open terminal) : ask its parent to collect it, then offer to end that parent
	local z=$1 zp=${X_PID[$1]}
	pr_parent "$z"
	say "It has ended already, so no signal reaches it. Only its parent can collect it:"
	say "$PARW"
	printf '\n'
	if [[ -z $PAR ]]; then
		term_close "its parent is not in this table" "$YE"
		return
	fi
	TGT=("$PAR")
	pr_print_targets
	pr_check || {
		term_close "the parent is left alone: $GMSG" "$YE"
		return
	}
	say "CHLD reminds the parent of it and is harmless for most programs."
	if ! pr_go "Send CHLD to"; then
		term_close "nothing was sent"
		return
	fi
	pr_send CHLD "$PAR"
	if [[ -n $GATE ]]; then
		term_close "nothing was sent"
		return
	fi
	sleep 1
	if ! pr_is_zombie "$zp"; then
		term_close "✔ collected" "$GR"
		return
	fi
	printf '\n'
	say "${YE}The parent did not collect it.${R} A zombie needs no memory, only its place in the process table."
	say "When the parent ends, the system collects it. That stops $PARW."
	if ! pr_go "End"; then
		term_close "the zombie stays" "$YE"
		return
	fi
	pk_escalate pr_send_pids "${X_PID[PAR]}"
	case $PK_RES in
	ended | forced) term_close "✔ the parent ended$(pr_is_zombie "$zp" || printf ', the zombie is gone')" "$GR" ;;
	*) term_close "the parent still runs" "$YE" ;;
	esac
}

do_on_proc() { # key title body : for the marked processes or the selection
	need_bk || return
	action_busy && return
	((SHEET <= 2)) && pr_targets || {
		not_here "$1" "select a process"
		return
	}
	term_open "$2 — ${#TGT[@]} process(es)"
	pr_print_targets
	"$3"
}

do_one() { # key title body : for the selected process
	need_bk || return
	action_busy && return
	((SHEET <= 1)) && sel_gi || {
		not_here "$1" "select a process on top or tree"
		return
	}
	TGT=("$GI")
	term_open "$2 — ${X_COMM[GI]} (pid ${X_PID[GI]})"
	"$3" "$GI"
}

threads_body() {
	page pr_threads "$1"
	term_close
}

PR_AWK_THREADS='
function load(  n, s, e, j, f) {
	for (e = length($0); e > 0; e--) if (substr($0, e, 1) == ")") break
	s = index($0, "("); n = $1 + 0
	split(substr($0, e + 2), f, " ")
	if (part == 1) { old[n] = f[12] + f[13]; return }
	nm = substr($0, s + 1, e - s - 1); gsub(/[\001-\037\177]/, "?", nm)
	c = (n in old && t2 > t1) ? (f[12] + f[13] - old[n]) * 100 / hz / (t2 - t1) : 0
	printf "  %8d %6.1f%% %10.2f  %s  %4s  %s\n", n, c, (f[12] + f[13]) / hz, f[1], f[37], nm
}
/^#T / { part++; if (part == 1) t1 = $2; else t2 = $2; next }
/^[0-9]+ \(/ { load() }'
pr_threads() { # idx : one row per thread, the busiest first
	local p=${X_PID[$1]} hz up
	printf 'THREADS of %s (pid %s)\n\n' "${X_COMM[$1]}" "$p"
	case $BK in
	linux)
		hz=$(getconf CLK_TCK 2>/dev/null)
		printf '  %8s %7s %10s  %s  %4s  %s\n' TID CPU SECONDS S CORE NAME
		{
			read -r up _ </proc/uptime
			printf '#T %s\n' "$up"
			cat "/proc/$p"/task/[0-9]*/stat
			sleep 1
			read -r up _ </proc/uptime
			printf '#T %s\n' "$up"
			cat "/proc/$p"/task/[0-9]*/stat
		} 2>/dev/null | awk -v hz="${hz:-100}" "$PR_AWK_THREADS" | LC_ALL=C sort -k2,2nr -k3,3nr
		;;
	win) wcmd powershell.exe -NoProfile -NonInteractive -Command "(Get-Process -Id $p).Threads | Sort-Object TotalProcessorTime -Descending | Format-Table Id,ThreadState,WaitReason,CurrentPriority,TotalProcessorTime -AutoSize | Out-String -Width 120" 2>/dev/null | tr -d '\r' ;;
	bsd) ps -M -p "$p" 2>/dev/null ;;
	*) printf '  needs PowerShell\n' ;;
	esac
}

pr_cpulist() { # "0-3,6" | all -> CPL (checked) and CPM (as a mask) ; 1 = not a list
	local t a b i IFS=','
	CPL="" CPM=0
	[[ $1 == all ]] && set -- "0-$((SY_NCPU - 1))"
	[[ $1 =~ ^[0-9]{1,4}(-[0-9]{1,4})?(,[0-9]{1,4}(-[0-9]{1,4})?)*$ ]] || return 1
	for t in $1; do
		a=$((10#${t%-*})) b=$((10#${t#*-}))
		((a <= b && b < SY_NCPU)) || return 1
		for ((i = a; i <= b && i < 63; i++)); do CPM=$((CPM | (1 << i))); done
	done
	CPL=$1
}

pr_root_for() { # idx : 0 = another user's process, so it needs root
	[[ ${EUID:-1} != 0 && ${X_USER[$1]} != "$ME" ]]
}

pr_ready() { # verb : guards, the question, and the pids are still those programs ; 1 = closed
	pr_check || {
		term_close "nothing to change" "$YE"
		return 1
	}
	pr_go "$1" || {
		term_close "unchanged"
		return 1
	}
	pr_fresh || {
		term_close "that process has ended — r scans again" "$YE"
		return 1
	}
	printf '\n'
	MARKS=" "
}

cpus_body() { # (open terminal, TGT set) on which processors they may run
	local a i l cur="" rc=0
	if [[ $BK == bsd ]]; then
		say "macOS has no way to tie a process to processors."
		term_close "not available on macOS" "$YE"
		return
	fi
	if [[ $BK == linux ]] && ! command -v taskset >/dev/null 2>&1; then
		say "taskset is not installed (package util-linux)."
		term_close "taskset is not installed" "$YE"
		return
	fi
	if [[ $BK == winlite ]] || ((SY_NCPU < 2)) || { ((SY_NCPU > 63)) && pr_wbk; }; then
		term_close "not available here" "$YE"
		return
	fi
	if [[ $BK == linux ]]; then
		while read -r l a; do [[ $l == Cpus_allowed_list: ]] && cur=$a; done 2>/dev/null <"/proc/${X_PID[TGT[0]]}/status"
	fi
	say "This machine has processors 0 to $((SY_NCPU - 1)). It holds until the process ends; for a"
	say "service, CPUAffinity= in its unit makes it last."
	printf '\n'
	ask a "  Run only on (0-3,6 or all${cur:+; now $cur}): "
	a=${a// /}
	[[ -n $a ]] || {
		term_close "unchanged"
		return
	}
	pr_cpulist "$a" || {
		say "${YE}\"$a\" is no list of processors from 0 to $((SY_NCPU - 1)).${R}"
		term_close "unchanged"
		return
	}
	pr_ready "Keep to processors $CPL:" || return
	if pr_wbk; then
		pr_pids_of "${TGT[@]}"
		a=${PIDS% }
		run_shown wcmd powershell.exe -NoProfile -NonInteractive -Command "\$ErrorActionPreference='Stop'; Get-Process -Id ${a// /,} | ForEach-Object { \$_.ProcessorAffinity = [IntPtr][Int64]$CPM }" || rc=1
	else
		for i in "${TGT[@]}"; do
			if pr_root_for "$i"; then
				run_shown as_root taskset -a -c -p "$CPL" "${X_PID[i]}" || rc=1
			else run_shown taskset -a -c -p "$CPL" "${X_PID[i]}" || rc=1; fi
		done
	fi
	if ((rc == 0)); then term_close "✔ processors $CPL" "$GR"; else term_close "✖ not changed for all of them" "$RE"; fi
}

ionice_body() { # (open terminal, TGT set)
	local a i cur="" rc=0
	local -a pre=()
	if [[ $BK != linux ]] || ! command -v ionice >/dev/null 2>&1; then
		if [[ $BK == linux ]]; then say "ionice is not installed (package util-linux)."; else say "Only Linux has an I/O priority per process."; fi
		term_close "not available here" "$YE"
		return
	fi
	cur=$(ionice -p "${X_PID[TGT[0]]}" 2>/dev/null)
	say "idle: reads and writes only when nobody else does. 0 (first) to 7 (last): normal."
	say "It has an effect with the I/O scheduler bfq only: cat /sys/block/*/queue/scheduler"
	printf '\n'
	ask a "  I/O priority (idle or 0-7${cur:+; now $cur}): "
	case $a in
	idle) set -- -c 3 ;;
	[0-7]) set -- -c 2 -n "$a" ;;
	"")
		term_close "unchanged"
		return
		;;
	*)
		say "${YE}\"$a\" is not idle or 0 to 7.${R}"
		term_close "unchanged"
		return
		;;
	esac
	pr_ready "Set I/O priority $a for" || return
	for i in "${TGT[@]}"; do
		pre=()
		pr_root_for "$i" && pre=(as_root)
		SHOWN_AS="${pre[0]:+sudo }ionice $* -p ${X_PID[i]}   (and its threads)"
		# ionice sets one thread; a thread that ended meanwhile is no failure.
		# shellcheck disable=SC2016
		run_shown ${pre[@]+"${pre[@]}"} sh -c 'p=$1 rc=0; shift
for t in /proc/"$p"/task/*; do ionice "$@" -p "${t##*/}" || [ ! -d "$t" ] || rc=1; done
exit $rc' sh "${X_PID[i]}" "$@" || rc=1
	done
	if ((rc == 0)); then term_close "✔ I/O priority $a" "$GR"; else term_close "✖ not changed for all of them" "$RE"; fi
}

# strace ends on TERM, lets the process go and prints its table. Run as one
# command, so that a root strace can be ended by what started it.
PR_STRACE='strace -c -f -p "$1" & p=$!
trap "kill $p 2>/dev/null" INT TERM HUP
n=0
while [ "$n" -lt "$2" ] && kill -0 "$p" 2>/dev/null; do sleep 1; n=$((n + 1)); done
kill "$p" 2>/dev/null && { wait "$p"; exit 0; }
wait "$p"'
trace_body() { # idx (open terminal) : a summary, never the data that passes through
	local i=$1 p=${X_PID[$1]} a n scope=0 opt=""
	local -a pre=()
	TGT=("$i")
	pr_print_targets
	if [[ $BK != linux ]]; then
		say "Tracing is offered on Linux only (strace, gdb)."
		term_close "not available here" "$YE"
		return
	fi
	pr_own_sets
	pr_guard "$i"
	if ((GL)) || [[ ${X_ST[i]} == Z* ]]; then
		say "${RE}${GMSG:-it has ended already}: nothing is attached to it.${R}"
		term_close "not attached: ${GMSG:-a zombie}" "$YE"
		return
	fi
	command -v strace >/dev/null 2>&1 && opt+="s"
	command -v gdb >/dev/null 2>&1 && opt+="g"
	if [[ -z $opt ]]; then
		say "Neither strace nor gdb is installed."
		term_close "strace and gdb are not installed" "$YE"
		return
	fi
	say "${YE}Attaching slows the process down a lot, or stops it for a moment; a program that"
	say "watches its own timing can fail.${R}"
	[[ $opt == *s* ]] && say "${B}s${R}  strace: which system calls it makes, how often and how long. Counts only."
	[[ $opt == *g* ]] && say "${B}g${R}  gdb: where each thread stands right now. Names of functions, no values."
	say "${DI}No arguments and no memory are shown, since they can hold passwords; nothing is saved.${R}"
	printf '\n'
	ask a "  Which one [${opt/sg/s/g}, empty cancels]: "
	case $a in [sg]) ;; *) a="" ;; esac
	if [[ -z $a || $opt != *"$a"* ]]; then
		term_close "nothing was attached"
		return
	fi
	n=5
	if [[ $a == s ]]; then
		ask n "  For how many seconds (1-60)? " 5
		[[ $n =~ ^[1-9][0-9]?$ ]] && ((n <= 60)) || {
			term_close "1 to 60 seconds: nothing was attached" "$YE"
			return
		}
	fi
	{ read -r scope </proc/sys/kernel/yama/ptrace_scope; } 2>/dev/null
	if [[ ${EUID:-1} != 0 ]] && { pr_root_for "$i" || ((scope > 0)); }; then
		[[ -n $SUDO ]] || {
			term_close "this needs root, and sudo is missing" "$YE"
			return
		}
		pre=(as_root)
	fi
	pr_ready "Attach to" || return
	if [[ $a == s ]]; then
		SHOWN_AS="${pre[0]:+sudo }strace -c -f -p $p   (ended after $n s)"
		run_shown ${pre[@]+"${pre[@]}"} sh -c "$PR_STRACE" sh "$p" "$n"
	else
		run_shown ${pre[@]+"${pre[@]}"} env DEBUGINFOD_URLS= gdb -nx -batch -iex "set auto-load off" \
			-iex "set print frame-arguments none" -p "$p" -ex "thread apply all backtrace 30"
	fi
	if ((RC == 0)); then term_close "✔ detached" "$GR"; else term_close "✖ it could not attach" "$RE"; fi
}

# --- For scripts ------------------------------------------------------------------
pr_json_more() {
	local i
	js_table oom_kills
	for ((i = 0; i < ${#O_T[@]}; i++)); do
		js_row time# "${O_T[i]}" pid# "${O_PID[i]}" name "${O_NM[i]}" memory_kb# "${O_KB[i]}" cgroup "${O_CG[i]}" reason "${O_SC[i]}"
	done
	js_table core_dumps
	for ((i = 0; i < ${#CO_T[@]}; i++)); do
		js_row time# "${CO_T[i]}" program "${CO_NM[i]}" pid# "${CO_PID[i]}" bytes# "${CO_SZ[i]}" mode "${CO_MODE[i]}" file "${CO_F[i]}"
	done
	js_table cgroups
	for ((i = 0; i < ${#G_PATH[@]}; i++)); do
		pr_pct "${G_CPU[i]:-0}"
		js_row path "${G_PATH[i]}" memory_kb# "${G_MEM[i]}" limit_kb# "${G_MAX[i]}" peak_kb# "${G_PEAK[i]}" cpu "${G_CPU[i]:+$PCT}" \
			tasks# "${G_PIDS[i]}" oom_kills# "${G_OOM[i]}"
	done
	js_table rules
	for ((i = 0; i < ${#RU_KIND[@]}; i++)); do
		pr_rule_words "$i"
		js_row kind "${RU_KIND[i]}" process "${RU_NAME[i]}" limit# "${RU_LIM[i]}" minutes# "${RU_MIN[i]}" state "${RU_ST[i]}" now "$RNOW"
	done
}

pr_plain_more() {
	local i s="" n=0
	for i in 8 9 10; do
		pr_psi "$i" || continue
		pr_pct "$PS60"
		s+="${s:+ · }$PSN $PCT"
	done
	[[ -n $s ]] && printf '\n  PRESSURE (1 min)  %s\n' "$s"
	for ((i = 0; i < ${#X_PID[@]}; i++)); do
		s="_XF_${X_PID[i]}"
		[[ -n ${!s:-} ]] || continue
		((n++)) || printf '\n  NEAR THE LIMIT OF OPEN FILES\n'
		pr_ext "$i"
		printf '  %7s  %s of %s (%s%%)  %s\n' "${X_PID[i]}" "$E_FD" "$E_LIM" "${!s}" "${X_COMM[i]}"
	done
	if ((${#O_T[@]})); then
		printf '\n  KILLED FOR MEMORY\n'
		for ((i = 0; i < ${#O_T[@]} && i < 10; i++)); do
			pr_ago "${O_T[i]}"
			pr_kb "${O_KB[i]}"
			printf '  %7s  %-16s %8s  %s ago  %s\n' "${O_PID[i]}" "${O_NM[i]}" "$KBX" "$AGO" "${O_CG[i]}"
		done
	fi
	((${#CO_T[@]})) && printf '\n  CORE DUMPS  %s, newest: %s\n' "${#CO_T[@]}" "${CO_F[0]}"
	if ((${#RU_KIND[@]})) && [[ -n ${_TUI_LIB_LOADED:-} ]]; then
		printf '\n  RULES\n'
		for ((i = 0; i < ${#RU_KIND[@]}; i++)); do
			pr_rule_words "$i"
			printf '  %-8s %-24s %s (now %s)\n' "${RU_ST[i]}" "${RU_NAME[i]}" "$RW" "$RNOW"
		done
	fi
	return 0
}

tool_check() { # --check [rules] [NAME…] : lib/check.sh holds the contract
	local i a only=0 v n=0 last
	local -a args=()
	if [[ -z ${_CHECK_LIB_LOADED:-} || -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'proc: --check needs lib/check.sh and lib/tui.sh from the toolbox\n' >&2
		return 3
	fi
	for a in "$@"; do if [[ $a == rules ]]; then only=1; else args+=("$a"); fi; done
	ck_begin proc ${args[@]+"${args[@]}"} || return "$CK_RC"
	pr_backend
	pr_mypid
	pr_rules_load
	if [[ $BK == none ]] || ! pr_state_dir; then
		ck_add unknown - "${BK_NOTE:-cannot make a temp folder}"
		ck_end
		return
	fi
	if ((only && ! RU_BAD && ${#RU_KIND[@]} == 0)); then
		rm -rf -- "$STATE_DIR"
		ck_add unknown - "there are no rules (${WATCH_FILE##*/})"
		ck_end
		return
	fi
	# Two samples: CPU use is what happened in between.
	scan_apply "$(scan_job quick)"
	if [[ $BK != bsd ]]; then
		sleep 1
		if ((only)); then scan_apply "$(scan_job quick)"; else scan_apply "$(scan_job full x)"; fi
	elif ((! only)); then scan_apply "$(scan_job full x)"; fi
	rm -rf -- "$STATE_DIR"
	if ((${#X_PID[@]} == 0)); then
		ck_add unknown - "${BK_NOTE:-the process table could not be read}"
		ck_end
		return
	fi
	((RU_BAD)) && ck_add warn - "$RU_BAD line(s) of ${WATCH_FILE##*/} could not be read"
	for ((i = 0; i < ${#RU_KIND[@]}; i++)); do
		pr_rule_words "$i"
		a="${RU_KIND[i]}:${RU_NAME[i]}" v=ok
		if [[ ${RU_ST[i]} == bad ]]; then
			v=warn
			[[ ${RU_KIND[i]} == run ]] && v=crit
		fi
		last=""
		if [[ -n ${RU_SINCE[i]} ]]; then
			pr_dur $((SY_NOW - RU_SINCE[i]))
			last=" since $DUR"
		fi
		ck_add "$v" "$a" "$RW, now $RNOW$last"
	done
	((${#RU_KIND[@]})) && scan_rules_keep
	if ((! only)); then
		n=0
		for ((i = 0; i < ${#X_PID[@]}; i++)); do
			v="_XF_${X_PID[i]}"
			[[ -n ${!v:-} ]] || continue
			n=$((n + 1))
			pr_ext "$i"
			ck_level "${!v}" 80 95
			ck_add "$CK_LV" files "${X_COMM[i]} (pid ${X_PID[i]}) has $E_FD of $E_LIM files open"
		done
		if [[ $BK != linux ]]; then
			ck_add na files "only Linux tells the limit per process"
		elif ((n == 0)); then ck_add ok files "no process is near its limit of open files"; fi
		ck_num PROC_OOM_HOURS 24
		n=0
		for ((i = 0; i < ${#O_T[@]}; i++)); do ((SY_NOW - O_T[i] < CK_N * 3600)) && n=$((n + 1)); done
		case $O_SRC in
		journal | dmesg)
			if ((n)); then
				pr_ago "${O_T[0]}"
				ck_add warn oom "$n killed for memory in $CK_N h, last ${O_NM[0]} $AGO ago"
			else ck_add ok oom "nothing was killed for memory in $CK_N h"; fi
			;;
		denied) ck_add na oom "only root may read the kernel log" ;;
		*) ck_add na oom "no kernel log here" ;;
		esac
		v=""
		for i in 8 9 10; do
			pr_psi "$i" || continue
			v=1
			ck_level "$PS300" "$PSW" "$PSC"
			pr_pct "$PS300"
			ck_add "$CK_LV" pressure "$PSN: something waited for it $PCT of the last 5 minutes"
		done
		[[ -n $v ]] || ck_add na pressure "this kernel does not measure it"
	fi
	ck_end
}

# --- Non-interactive output (works without lib/tui.sh) --------------------------
print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'proc: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	pr_backend
	pr_mypid
	if [[ $BK == none ]] || ! pr_state_dir; then
		js_open proc
		js_val error "${BK_NOTE:-cannot make a temp folder}"
		js_close
		return 1
	fi
	pr_rules_load
	scan_apply "$(scan_job full xg)"
	# A second sample turns lifetime averages into current CPU use.
	if [[ $BK != bsd ]]; then
		sleep 1
		scan_apply "$(scan_job quick xg)"
	fi
	rm -rf -- "$STATE_DIR"
	js_open proc
	js_val backend "$BK" cores# "$SY_NCPU" load "${SY_LOAD#-}" uptime_seconds# "$SY_UP" memory_total_kb# "$SY_MT" \
		memory_available_kb# "$SY_MA" swap_total_kb# "$SY_ST" swap_free_kb# "$SY_SF" count# "$SY_NP" zombies# "$SY_NZ"
	pr_pct "$SY_CPU"
	js_val cpu "$PCT" kernel_log "$O_SRC"
	for i in 8 9 10; do
		pr_psi "$i" && js_val "pressure_${PSN}_60s" "$(pr_pct "$PS60" && printf '%s' "$PCT")"
	done
	js_table processes # by CPU, without kernel threads
	for i in $ORD_c; do
		((X_K[i] == 1)) && continue
		pr_pct "${X_CPU[i]}"
		pr_ext "$i"
		js_row pid# "${X_PID[i]}" parent# "${X_PPID[i]}" user "${X_USER[i]}" cpu "$PCT" memory_kb# "${X_RSS[i]}" \
			uptime_seconds# "${X_ET[i]}" command "${X_ARGS[i]}" state "${X_ST[i]#-}" threads# "${X_THR[i]}" swap_kb# "$E_SW" \
			read_kb_per_second# "$E_RR" written_kb_per_second# "$E_WR" open_files# "$E_FD" open_files_limit# "$E_LIM"
	done
	pr_json_more
	js_close
}

print_plain() {
	local i n=0 a used=0 sw="none"
	pr_backend
	pr_mypid
	printf '\n  %s %s\n' "PROCESS MANAGER" "$TOOLBOX_VERSION"
	if [[ $BK == none ]]; then
		printf '  %s\n\n' "$BK_NOTE"
		return 1
	fi
	pr_state_dir || {
		printf '  cannot make a temp folder\n\n'
		return 1
	}
	pr_rules_load
	scan_apply "$(scan_job full x)"
	# A second sample turns lifetime averages into current CPU use.
	if [[ $BK != bsd ]]; then
		sleep 1
		scan_apply "$(scan_job quick x)"
	fi
	rm -rf -- "$STATE_DIR"
	((SY_MT > 0)) && used=$(((SY_MT - SY_MA) * 100 / SY_MT))
	((SY_ST > 0)) && sw="$(((SY_ST - SY_SF) * 100 / SY_ST))%"
	pr_pct "$SY_CPU"
	pr_dur "$SY_UP"
	pr_kb "$SY_MT"
	printf '  %s · %s cores · cpu %s · memory %s%% of %s · swap %s · load %s · up %s\n' \
		"$BK" "$SY_NCPU" "$PCT" "$used" "$KBX" "$sw" "${SY_LOAD:--}" "$DUR"
	printf '  %s processes · %s running · %s stopped · %s zombie · %s threads · %s users\n' \
		"$SY_NP" "$SY_NR" "$SY_NS" "$SY_NZ" "$SY_NT" "$SY_NU"
	printf '\n  TOP BY CPU\n'
	printf '  %7s %7s  %-12s %6s %8s %8s  %s\n' PID PPID USER CPU MEM UPTIME COMMAND
	for i in $ORD_c; do
		((X_K[i] == 1)) && continue
		pr_pct "${X_CPU[i]}"
		pr_kb "${X_RSS[i]}"
		pr_dur "${X_ET[i]}"
		a=${X_ARGS[i]}
		((${#a} > 60)) && a="${a:0:59}~"
		printf '  %7s %7s  %-12.12s %6s %8s %8s  %s\n' "${X_PID[i]}" "${X_PPID[i]}" "${X_USER[i]}" "$PCT" "$KBX" "$DUR" "$a"
		n=$((n + 1))
		((n >= 25)) && break
	done
	printf '\n  APPS BY MEMORY\n'
	printf '  %-28s %6s %7s %9s\n' NAME COUNT CPU MEMORY
	n=0
	for i in $ORD_am; do
		((A_K[i] == 1)) && continue
		pr_pct "${A_CPU[i]}"
		pr_kb "${A_RSS[i]}"
		pr_short "${A_NAME[i]}"
		printf '  %-28.28s %6s %7s %9s\n' "$SN" "${A_N[i]}" "$PCT" "$KBX"
		n=$((n + 1))
		((n >= 10)) && break
	done
	pr_plain_more
	printf '\n  %s\n\n' "Run ./cli.sh proc in a terminal for the interactive UI."
	return 0
}

usage() { # the header from line 5 to its closing rule, without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		[[ $l == "# ===="* ]] && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_PK_LIB_LOADED:-} ]]; then
		printf 'proc: missing shared library: %s\n' "$TUI_LIB / $PK_LIB" >&2
		printf 'proc: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'proc: ./cli.sh proc --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="PROCESS MANAGER"
	TUI_DWG="PRC-012"
	IDLE_EVERY=1 # live CPU: the second sample and auto-refresh ride the idle tick
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	[[ -n $ME ]] || ME=$(id -un 2>/dev/null)
	pr_backend
	pr_mypid
	pr_rules_load
	# A Windows scan is one PowerShell call (about a second of CPU): refresh
	# less often there unless PROC_REFRESH says otherwise.
	[[ $BK == win && -z ${PROC_REFRESH:-} ]] && AUTO=10

	init_term
	refresh_size
	trap 'bg_cleanup; restore_term; [[ -n $STATE_DIR ]] && rm -rf -- "$STATE_DIR"' EXIT
	trap on_signal INT TERM HUP
	printf '\e[2J\e[H'
	build_list
	start_scan "" full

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
		printf 'proc: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
