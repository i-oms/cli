#!/usr/bin/env bash
# ============================================================================
#  PROCESS MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Processes, CPU and memory, trees, apps, signals and priorities.
#  Sheets 01 top  02 tree  03 apps (grouped by name)  04 system
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–4  a sheet
#         Enter  actions menu · apps: show its processes · system: open row
#         K kill (TERM, wait, then KILL)  x send a signal  t pause/resume
#         N renice  T kill the whole tree  f follow a subtree  v view
#         Space mark (top, apps) / fold (tree)  a mark all / unfold all
#         S sort: cpu · memory · pid · name · cpu time   m only mine
#         w what was running at a time (from the metrics tool)
#         p show kernel/system  A auto-refresh off/2/5/10 s  r refresh
#         / find  ? help  s settings  q quit (toolbox: q/b back, Q quit all)
#  Mouse  click row = select · click again = Enter · wheel = scroll
#  Flags  -l / --list   system summary + top processes; --list --json: all, JSON
#         -h / --help   this text
#  Env    PROC_BACKEND=linux|bsd|win|winlite  PROC_REFRESH=0|2|5|10 (5; 10 win)
#  Needs  ps + /proc (Linux), ps + sysctl (macOS), powershell.exe or
#         tasklist.exe (Windows); sudo for other users' processes
#  Config settings.conf next to this script (saved by s)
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
# lib/procs.sh asks this backend whether the Windows process table is in use.
PK_WIN_FN=pr_wbk

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 top  1 tree  2 apps  3 system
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
TUI_NAME="Process Manager"
SUBTITLE="processes, resources, signals"
SHEET_FULL=(TOP TREE APPS SYSTEM)
SHEET_ABBR=(TOP TREE APPS SYS)
SHEET_COUNTED=(1 1 1 0)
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
CNT=(0 0 0 "")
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

SORT_T=c  # top / tree: c cpu · m memory · p pid · n name · t cpu time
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
ORD_c="" ORD_m="" ORD_p="" ORD_n="" ORD_t=""
ORD_ac="" ORD_am="" ORD_an="" ORD_ak=""
# Tree (built in the parent from the last scan)
T_ORD=() T_PFX=()
# System
SY_NCPU=0 SY_LOAD="" SY_MT=0 SY_MA=0 SY_ST=0 SY_SF=0 SY_UP=0 SY_CPU=0
SY_NP=0 SY_NR=0 SY_NZ=0 SY_NS=0 SY_NT=0 SY_NU=0
H_SCPU="" H_SMEM=""
V_ROWS=("CPU" "Memory" "Swap" "Load" "Uptime" "Processes" "Top CPU" "Top memory")
VARS="" # indirect lookup variables made by scan_apply (unset on the next one)
XVARS=""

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
	usr = (pid in u) ? u[pid] : "?"
	args = (pid in ar) ? ar[pid] : ""
	if (args == "") args = "[" comm "]"
	printf "R|%d|%d|%s|%.0f|-1|%.0f|%.0f|%s|%s|%s|%d|%s|%s\n", pid, f[2], clean(usr), acc, f[22] * pg, et, f[1], f[17], f[18], k, clean(comm), clean(args)
}
END {
	if (ma == "") ma = mf + mb + mc
	printf "Y|%d|%.0f|%.0f|%.0f|%.0f|%s|%.0f|%.0f|%.0f\n", nc, mt, ma, swt, swf, la, up, idle, tot
	printf "N|%.0f\n", up * 100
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
foreach($p in Get-CimInstance Win32_Process){ $c=0; if($p.CreationDate){$c=$p.CreationDate.ToUniversalTime().Ticks}; $cl=([string]$p.CommandLine) -replace "[|`r`n`t]"," "; "W|"+$p.ProcessId+"|"+$p.ParentProcessId+"|"+([UInt64]$p.KernelModeTime+[UInt64]$p.UserModeTime)+"|"+$p.WorkingSetSize+"|"+$p.SessionId+"|"+$p.ThreadCount+"|"+$p.Priority+"|"+$c+"|"+($p.Name -replace "\|","!")+"|"+$cl }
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
		args = f[11]
		for (j = 12; j <= m; j++) args = args "!" f[j]
		sess = f[6]
		usr = (sess == me) ? uname : ((sess == 0) ? "SYSTEM" : "session " sess)
		et = (f[9] > 0 && now > f[9]) ? (now - f[9]) / 10000000 : 0
		k = (f[2] == 0) ? 1 : 0
		comm = f[10]
		if (args == "" || args ~ /^ *$/) args = comm
		printf "R|%d|%d|%s|%.0f|-1|%.0f|%.0f|-|p%s|%s|%d|%s|%s\n", f[2], f[3], usr, f[4] / 100000, f[5] / 1024, et, f[8], f[7], k, comm, args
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
#   K|key|sortable|idx     (c m p n t for processes, ac am an ak for apps;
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
}
$1 == "R" { n++; for (j = 2; j <= 14; j++) F[n, j] = $j; next }
$1 == "Y" { nc = $2; mt = $3; ma = $4; swt = $5; swf = $6; la = $7; up = $8; idle = $9; tot = $10; next }
$1 == "N" { now = $2; next }
END {
	dn = now - pnow
	if (nc < 1) nc = 1
	print "N " now > nprev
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
		x = i - 1
		printf "P|%d|%s|%s|%s|%d|%d|%.0f|%.0f|%s|%s|%s|%d|%.0f|%s|%s\n", x, pid, F[i, 3], F[i, 4], c, mm, rss, et, F[i, 9], F[i, 10], F[i, 11], k, acc, F[i, 13], F[i, 14]
		if (!k) {
			np++; csum += c; s = F[i, 9]
			if (s ~ /^R/) nr++
			else if (s ~ /^Z/) nz++
			else if (s ~ /^[Tt]/) ns++
			nth += F[i, 11]
			if (!(F[i, 4] in us)) { us[F[i, 4]] = 1; nu++ }
		}
		printf "K|c|%010d|%d\n", 999999999 - c, x
		printf "K|m|%015.0f|%d\n", 999999999999999 - rss, x
		printf "K|p|%010d|%d\n", pid, x
		printf "K|n|%s|%d\n", tolower(F[i, 13]), x
		printf "K|t|%015.0f|%d\n", 999999999999999 - acc, x
		nm = F[i, 13]
		if (!(nm in ai)) { na++; ai[nm] = na; an[na] = nm }
		a = ai[nm]; acnt[a]++; acpu[a] += c; arss[a] += rss; amem[a] += mm
		apid[a] = apid[a] ((apid[a] == "") ? "" : " ") pid
		if (k) akr[a] = 1
	}
	close(nprev)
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

pr_raw_linux() {
	local hz="" pg=""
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
		awk -v uname="$ME" "$PR_AWK_WIN"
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

scan_job() { # [full|quick] -> F, P/A/K/S, then Q/U/D on a full scan
	prog_total 2
	local mode=${1:-quick} prev nprev
	printf 'F|%s\n' "$mode"
	pr_state_dir || {
		printf 'E|cannot make a temp folder\n'
		return 0
	}
	prev="$STATE_DIR/prev"
	nprev="$STATE_DIR/prev.new"
	[[ -e $prev ]] || : >"$prev"
	prog_step
	case $BK in
	linux) pr_raw_linux ;;
	bsd) pr_raw_bsd ;;
	win) pr_raw_win ;;
	winlite) pr_raw_winlite ;;
	*)
		printf 'E|%s\n' "${BK_NOTE:-no process table}"
		return 0
		;;
	esac | awk -v prev="$prev" -v nprev="$nprev" "$PR_AWK_MAIN" | LC_ALL=C sort -t'|' -k1,1 -k2,2 -k3,3 -k4,4n |
		awk -F'|' '# one K|key|i i i line per order: the UI reads lines, not thousands of them
			$1 == "K" { if ($2 != k) { if (k != "") print s; k = $2; s = "K|" k "|" } s = s $NF " "; next }
			k != "" { print s; k = "" }
			{ print }
			END { if (k != "") print s }'
	[[ -s $nprev ]] && mv -f -- "$nprev" "$prev" 2>/dev/null
	[[ $mode == full ]] && pr_extras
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
	ORD_c="" ORD_m="" ORD_p="" ORD_n="" ORD_t="" ORD_ac="" ORD_am="" ORD_an="" ORD_ak=""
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
		K) case $a in c | m | p | n | t | ac | am | an | ak) printf -v "ORD_$a" '%s' "${f[2]:-}" ;; esac ;;
		S)
			SY_NCPU=$a SY_LOAD=${f[2]:-} SY_MT=${f[3]:-} SY_MA=${f[4]:-} SY_ST=${f[5]:-} SY_SF=${f[6]:-} SY_UP=${f[7]:-} SY_CPU=${f[8]:-}
			SY_NP=${f[9]:-} SY_NR=${f[10]:-} SY_NZ=${f[11]:-} SY_NS=${f[12]:-} SY_NT=${f[13]:-} SY_NU=${f[14]:-}
			;;
		F)
			if [[ $a == full ]]; then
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
start_scan() { # [toast when finished] [full|quick]
	SCAN_DONE_MSG=${1:-}
	local mode=${2:-full}
	if [[ $mode == quick ]]; then BUSY_MSG="live"; else BUSY_MSG="reading processes…"; fi
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking: a fork alone is ~250 ms on Windows
	prog_begin
	[[ $mode == full ]] && LAST_FULL=$SECONDS
	bg_start scan_job "$mode" && return 0
	JOB=""
	scan_apply "$(scan_job "$mode")"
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
	0 | 1) COLH=("PID NAME" CPU MEMORY MEM:6:r USER:16 UPTIME:8:r THREADS:7:r COMMAND:70) ;;
	2) COLH=("APP (PROCESSES)" CPU MEMORY MEM:6:r PIDS:40) ;;
	3) COLH=(ITEM STATE "") ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1
	case $SHEET in
	0 | 1)
		pr_pct "${X_MEM[i]}"
		pr_dur "${X_ET[i]}"
		ROWC=("$PCT" "${X_USER[i]}" "$DUR" "${X_THR[i]}" "${X_ARGS[i]}")
		;;
	2)
		pr_pct "${A_MEM[i]}"
		ROWC=("$PCT" "${A_PIDS[i]}")
		;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i r v nm nocase=0 hay
	CNT=(0 0 0 "")
	if [[ $BK != pending && $BK != none ]]; then
		for ((i = 0; i < ${#X_PID[@]}; i++)); do pr_shown "$i" && CNT[0]=$((CNT[0] + 1)); done
		CNT[1]=${#T_ORD[@]}
		CNT[2]=${#A_NAME[@]}
	fi
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if [[ $BK != pending && $BK != none ]]; then
		case $SHEET in
		0)
			v="ORD_$SORT_T"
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
			for ((i = 0; i < ${#V_ROWS[@]}; i++)); do
				sys_row "$i"
				add_row "$i" "${V_ROWS[$i]}" "$SR_ST" "$SR_C" "" "${V_ROWS[$i]} $SR_ST"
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

item_key() { # sheet index -> IK (marks: processes on TOP, apps on APPS)
	case $1 in
	0) IK="p${X_PID[$2]:-}" ;;
	2)
		pr_safe "${A_NAME[$2]:-}"
		IK="a$SK"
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
	cta_mark
	dl_cta "$SC" "$SW" "actions"
	jump_to "$i"
	if pr_wbk; then
		dl_keys "K|kill" "T|kill tree" "N|priority" "f|follow" "v|view"
	elif [[ $SW == stopped ]]; then
		dl_keys "t|resume" "K|kill" "x|signal" "N|nice" "T|kill tree" "f|follow" "v|view" ${JT:+"O|open $JT"}
	else
		dl_keys "K|kill" "x|signal" "t|pause" "N|nice" "T|kill tree" "f|follow" "v|view" ${JT:+"O|open $JT"}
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
		;;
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
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("K|kill" "x|signal" "t|pause" "N|nice" "T|tree" "S|sort" "f|follow" "m|mine" "v|view" "A|auto") ;;
	1) KK=("Space|fold" "K|kill" "T|tree" "f|follow" "x|signal" "a|unfold" "v|view" "A|auto") ;;
	2) KK=("Space|mark" "K|kill all" "x|signal" "S|sort" "A|auto") ;;
	3) KK=("A|auto" "p|kernel" "w|what ran at") ;;
	esac
}

pr_sort_word() { # key -> SW2
	case $1 in
	c) SW2=cpu ;;
	m) SW2=memory ;;
	p) SW2=pid ;;
	n) SW2=name ;;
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
		else
			EMSG="nothing here"
		fi
		;;
	esac
}

on_return() { start_scan "" quick; }

cmd_label() { # cmd... -> SHOWN, as the user would type it (sudo when it applies)
	local pre="" w
	case $1 in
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      actions menu · apps: its processes"
		"${B}/${R}              search (pid, name, user, command)"
		""
		"${A}act${R}            ${B}K${R} kill: TERM, wait 3 s, then KILL"
		"               ${B}x${R} any signal ${DI}·${R} ${B}t${R} pause / resume"
		"               ${B}N${R} nice / priority ${DI}·${R} ${B}T${R} kill the whole tree"
		"${A}marks${R}          ${B}Space${R} mark (top, apps) ${DI}·${R} ${B}a${R} all ${DI}·${R} ${B}Esc${R} none"
		"${A}tree${R}           ${B}Space${R} fold ${DI}·${R} ${B}a${R} unfold all ${DI}·${R} ${B}f${R} follow a subtree"
		"${A}view${R}           ${B}S${R} sort ${DI}·${R} ${B}m${R} only mine ${DI}·${R} ${B}p${R} kernel / system"
		"               ${B}v${R} details ${DI}·${R} ${B}A${R} auto-refresh ${DI}·${R} ${B}r${R} refresh"
		"               ${B}O${R} open docker ${DI}·${R} ${B}w${R} what ran at a time (metrics)"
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
	if [[ $MARKS != " " && ($SHEET == 0 || $SHEET == 2) ]]; then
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
	((SHEET == 3)) && {
		not_here K "select a process (top, tree or apps)"
		return
	}
	pr_targets || return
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
	((SHEET == 3)) && {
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
	need_bk || return
	action_busy && return
	if pr_wbk; then
		toast "t: pausing a process is not available on Windows" "$YE"
		return
	fi
	((SHEET == 3)) && {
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
	((SHEET == 3)) && {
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
		case $SORT_T in c) SORT_T=m ;; m) SORT_T=p ;; p) SORT_T=n ;; n) SORT_T=t ;; *) SORT_T=c ;; esac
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
	build_list
	toast "sorted by $SW2" ""
}

do_space() { # Space : mark (top, apps) / fold (tree)
	need_bk || return
	sel_gi || return
	case $SHEET in
	0 | 2)
		item_key "$SHEET" "$GI"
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
	*) not_here Space "marks work on top and apps" ;;
	esac
}

do_all() { # a : mark all shown / none (top, apps); unfold all (tree)
	need_bk || return
	local k all=1
	case $SHEET in
	0 | 2)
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
		;;
	1)
		COLL=" "
		pr_tree
		build_list
		toast "tree unfolded" ""
		;;
	*) not_here a "marks work on top and apps" ;;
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
		printf '  %sk%s kill   %sT%s kill tree   %sn%s priority   %sv%s view   %sEnter%s back\n\n' "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R"
	else
		printf '  %sk%s kill   %sx%s signal   %st%s pause/resume   %sn%s nice   %sT%s kill tree   %sv%s view   %sEnter%s back\n\n' \
			"$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R" "$B" "$R"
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
	return 0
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
	scan_apply "$(scan_job full)"
	# A second sample turns lifetime averages into current CPU use.
	if [[ $BK != bsd ]]; then
		sleep 1
		scan_apply "$(scan_job quick)"
	fi
	rm -rf -- "$STATE_DIR"
	js_open proc
	js_val backend "$BK" cores# "$SY_NCPU" load "${SY_LOAD#-}" uptime_seconds# "$SY_UP" memory_total_kb# "$SY_MT" \
		memory_available_kb# "$SY_MA" swap_total_kb# "$SY_ST" swap_free_kb# "$SY_SF" count# "$SY_NP" zombies# "$SY_NZ"
	pr_pct "$SY_CPU"
	js_val cpu "$PCT"
	js_table processes # by CPU, without kernel threads
	for i in $ORD_c; do
		((X_K[i] == 1)) && continue
		pr_pct "${X_CPU[i]}"
		js_row pid# "${X_PID[i]}" parent# "${X_PPID[i]}" user "${X_USER[i]}" cpu "$PCT" memory_kb# "${X_RSS[i]}" \
			uptime_seconds# "${X_ET[i]}" command "${X_ARGS[i]}"
	done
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
	scan_apply "$(scan_job full)"
	# A second sample turns lifetime averages into current CPU use.
	if [[ $BK != bsd ]]; then
		sleep 1
		scan_apply "$(scan_job quick)"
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
	printf '\n  %s\n\n' "Run ./cli.sh proc in a terminal for the interactive UI."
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
	--check) # never fall through to the list: its exit 0 would read as "ok"
		printf 'proc: nothing to check here (no --check)\n' >&2
		exit 3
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
