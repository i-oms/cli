#!/usr/bin/env bash
# ============================================================================
#  METRICS  (part of CLI TOOLBOX; shows the toolbox release version)
#  What this machine did over time: CPU, memory, volumes, disks, network
#  Keys   ↑↓ / j k  move     ←→ / Tab / 1-7  sheet     Enter / o  open
#         t recorder on / off      e how often it records
#         T what was running at a time      x export CSV
#         r rescan   / find   ? help   s settings
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Mouse  click tab/row · click again = Enter · wheel = scroll
#  Flags  -l / --list [--json]  every sheet as text
#         --check [NAME]…   record, disk, cpu, memory, steal; exit 0-3
#         --sample [--prom FILE]   record once (the scheduler runs this)
#         --top WHEN   what was running: 03:12, "yesterday 03:12", -2h
#         --csv [SERIES RANGE]   24h, 7d or 30d (or 2026-12-29); --prom [FILE]
#         -h / --help  this
#  Env    MET_CPU_WARN=90 MET_MEM_WARN=95 MET_STEAL_WARN=10 (%, over MET_SUSTAIN=15 min)
#         MET_FULL_WARN=14 MET_FULL_CRIT=3 (days until a volume is full)
#         MET_RAW=2 MET_FINE=14 MET_KEEP=400 (days: every sample, 5 min, 1 hour)
#  Needs  awk; crontab or Task Scheduler for the recorder
#  Config state/ next to this script
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Metrics needs bash."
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
SELF_ABS="$SCRIPT_DIR/${SELF##*/}"
SETTINGS_FILE="${SCRIPT_DIR}/settings.conf"
ROOT_DIR="${SCRIPT_DIR%/*/*}"
FX=${MET_FIXTURES:-}
STATE_DIR=${MET_STATE:-"${SCRIPT_DIR}/state"}
case $STATE_DIR in /* | [A-Za-z]:*) ;; *) STATE_DIR=$PWD/$STATE_DIR ;; esac # cron starts elsewhere
PATH=$PATH:/usr/bin:/bin:/usr/sbin:/sbin # cron has a short one: sysctl, netstat
[[ -n $FX ]] && STATE_DIR=$FX/state

TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# The recorder runs every minute: it does without the screen's library.
if [[ "${BASH_SOURCE[0]}" != "$0" || ${1:-} != --sample ]]; then
	# shellcheck source=../../lib/tui.sh
	[[ -r $TUI_LIB ]] && . "$TUI_LIB"
fi
for _l in util dates check sched rows; do
	# shellcheck disable=SC1090
	[[ -r ${TUI_LIB%/*}/$_l.sh ]] && . "${TUI_LIB%/*}/$_l.sh"
done
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$ROOT_DIR"

NUM() { [[ ${!1:-} =~ ^[1-9][0-9]{0,3}$ ]] || printf -v "$1" '%s' "$2"; }
# How long to keep: the environment, else what record-on wrote for the scheduler.
[[ -r $STATE_DIR/recorder ]] && read -r _ _r _f _k <"$STATE_DIR/recorder" &&
	MET_RAW=${MET_RAW:-$_r} MET_FINE=${MET_FINE:-$_f} MET_KEEP=${MET_KEEP:-$_k}
NUM MET_CPU_WARN 90
NUM MET_MEM_WARN 95
NUM MET_STEAL_WARN 10
NUM MET_SUSTAIN 15
NUM MET_FULL_WARN 14
NUM MET_FULL_CRIT 3
NUM MET_RAW 2
NUM MET_FINE 14
NUM MET_KEEP 400
((MET_RAW >= 2)) || MET_RAW=2 # the DAY sheet reads single samples
((MET_FINE >= 8)) || MET_FINE=8 # WEEK reads the 5-minute values
((MET_FINE > MET_RAW)) || MET_FINE=$((MET_RAW + 1))
((MET_KEEP > MET_FINE)) || MET_KEEP=$((MET_FINE + 1))
MET_TAG=cli-toolbox-metrics

# --- State ------------------------------------------------------------------
SHEETS=7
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
TUI_NAME="Metrics"
SUBTITLE="what this machine did over time"
SHEET_FULL=(NOW DAY WEEK MONTH FORECAST PROCESSES RECORDER)
SHEET_ABBR=(NOW DAY WK MON FIT RAN REC)
SHEET_COUNTED=(0 0 0 0 0 0 0)
COUNT=0
MARKS=" " # no marks here
NMARK=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="open"
LOADED=0
JOB="" # scan
BUSY_MSG=""
SCAN_MSG=""
CNT=(0 0 0 0 0 0 0)
FACTS="rec every last age samples oldest size cpu mem steal nsus full"
for _l in $FACTS; do printf -v "F_$_l" '%s' ""; done
OSK=linux
case $OSTYPE in darwin*) OSK=macos ;; msys* | cygwin*) OSK=windows ;; linux*) ;; *) OSK=other ;; esac
[[ -n $FX && -r $FX/os ]] && read -r OSK <"$FX/os"
TZO=0 # seconds this machine is ahead of UTC, set by tz_load

# --- Collecting -----------------------------------------------------------------
# Every system is read into the same lines (tab between the fields):
#   T epoch uptime(seconds, "" = unknown) processors
#   U user system iowait steal idle    CPU ticks since the start, all processors
#   G series value                     a value as it is
#   C series count                     grows; the rate per second is recorded
#   B series milliseconds              grows; recorded as percent of the time
#   V mountpoint used size             KB; size = used + free for normal users
#   P pid start ticks rss(KB) name     a process, in the ticks of U
#   Q pid percent rss(KB) name         the same where the system gives percent
# state/prev holds the lines of the last sample; DELTA_AWK compares.
LIN_AWK='
function clean(s) { gsub(/[[:cntrl:]]/, "?", s); return s }
BEGIN {
	OFS = "\t"
	while ((getline l < "/proc/mounts") > 0) {
		split(l, a, " "); gsub(/\\040/, " ", a[2])
		if (a[4] ~ /^ro(,|$)/) ro[a[2]] = 1; else delete ro[a[2]]
	}
}
/^PIDS$/ { pids = 1; next }
!pids { # df -Pk
	if ($1 == "Filesystem") next
	if ($1 ~ /^(tmpfs|devtmpfs|none|udev|shm|squashfs|efivarfs|cgroup|rootfs|overlayfs)$/ || $1 ~ /^\/dev\/(loop|sr)/) next
	mp = $0; if (!match(mp, /^.*[ ]+[0-9]+[ ]+[0-9]+[ ]+-?[0-9]+[ ]+[0-9-]+%?[ ]+/)) next
	hd = substr(mp, 1, RLENGTH); mp = substr(mp, RLENGTH + 1)
	n = split(hd, a, " "); src = a[1]; for (i = 2; i <= n - 4; i++) src = src " " a[i]
	if (src == "overlay" && mp != "/") next
	if (mp ~ /^\/etc\/(hosts|hostname|resolv\.conf)$/ || mp ~ /^\/(var\/lib\/docker|snap|var\/snap|run)\//) next
	if (a[n - 1] <= 0 && (mp in ro)) next # an image, made full (composefs, erofs, iso)
	if ((src in seen) || a[n - 2] + a[n - 1] <= 0) next
	seen[src] = 1
	print "V", clean(mp), a[n - 2], a[n - 2] + a[n - 1]
	next
}
{ # /proc/PID
	f = $0 "/stat"; s = ""; k = 0
	while (k++ < 4 && (getline l < f) > 0) { s = s (k > 1 ? "?" : "") l; if (l ~ /\) [A-Za-z] -?[0-9]+ /) break }
	close(f)
	if (!match(s, /^[0-9]+ \(/)) next
	pid = s + 0; s = substr(s, RLENGTH + 1)
	e = 0; for (j = length(s); j > 0; j--) if (substr(s, j, 1) == ")") { e = j; break }
	if (!e) next
	nm = clean(substr(s, 1, e - 1)); split(substr(s, e + 2), p, " ")
	if (nm ~ /^kworker\//) nm = "kworker"
	print "P", pid, p[20], p[12] + p[13], int(p[22] * page / 1024), nm; np++
}
END {
	while ((getline l < "/proc/stat") > 0) {
		split(l, a, " ")
		if (a[1] == "cpu") cpu = "U" OFS a[2] + a[3] OFS a[4] + a[7] + a[8] OFS a[6] + 0 OFS a[9] + 0 OFS a[5]
		else if (a[1] ~ /^cpu[0-9]/) nc++
		else if (a[1] == "procs_blocked") print "G", "procs.blocked", a[2]
	}
	if ((getline l < "/proc/uptime") > 0) split(l, a, " ")
	print "T", now, a[1], nc ? nc : 1
	print cpu
	if ((getline l < "/proc/loadavg") > 0) { split(l, a, " "); print "G", "load1", a[1]; print "G", "load5", a[2] }
	while ((getline l < "/proc/meminfo") > 0) { split(l, a, " "); m[a[1]] = a[2] }
	av = ("MemAvailable:" in m) ? m["MemAvailable:"] : m["MemFree:"] + m["Buffers:"] + m["Cached:"]
	if (m["MemTotal:"] > 0) printf "G\tmem.used\t%.1f\n", 100 * (m["MemTotal:"] - av) / m["MemTotal:"]
	if (m["SwapTotal:"] > 0) printf "G\tswap.used\t%.1f\n", 100 * (m["SwapTotal:"] - m["SwapFree:"]) / m["SwapTotal:"]
	n = split(blk, b, " "); for (i = 1; i <= n; i++) isd[b[i]] = 1
	while ((getline l < "/proc/diskstats") > 0) {
		split(l, a, " "); d = a[3]
		if (!(d in isd) || d ~ /^(loop|ram|zram|dm-|md|sr|fd|nbd)[0-9]/) continue
		if (a[4] + a[8] == 0) continue
		printf "C\tdisk.read:%s\t%.0f\nC\tdisk.write:%s\t%.0f\nB\tdisk.busy:%s\t%.0f\n", d, a[6] * 512, d, a[10] * 512, d, a[13]
	}
	while ((getline l < "/proc/net/dev") > 0) {
		k = index(l, ":"); if (!k) continue
		d = substr(l, 1, k - 1); gsub(/ /, "", d); split(substr(l, k + 1), a, " ")
		if (d == "lo" || d ~ /^(veth|br-|docker|virbr|cni|flannel|cali|tunl|sit|ip6tnl|gre|erspan|vnet|tap)/) continue
		if (a[1] + a[9] == 0) continue
		printf "C\tnet.in:%s\t%.0f\nC\tnet.out:%s\t%.0f\n", clean(d), a[1], clean(d), a[9]
	}
	tw = al = 0
	while ((getline l < "/proc/net/sockstat") > 0) if (l ~ /^TCP:/) { split(l, a, " "); tw = a[7]; al = a[9] }
	# The full table only while it is small: on a busy proxy it alone costs a second.
	if (tw + al < 5000) {
		st["01"] = st["03"] = st["06"] = st["08"] = 0
		for (i = 1; i <= 2; i++) { f = i == 1 ? "/proc/net/tcp" : "/proc/net/tcp6"; while ((getline l < f) > 0) { split(l, a, " "); if (a[4] in st) st[a[4]]++ } }
		print "G", "tcp.established", st["01"]; print "G", "tcp.handshake", st["03"]; print "G", "tcp.timewait", st["06"]; print "G", "tcp.closewait", st["08"]
	} else {
		while ((getline l < "/proc/net/snmp") > 0) if (l ~ /^Tcp: [0-9]/) { split(l, a, " "); print "G", "tcp.established", a[10] }
		print "G", "tcp.timewait", tw
	}
	print "G", "procs", np + 0
}'

lin_raw() { # -> raw lines
	local -a b=() p
	local d t=() v
	for d in /sys/block/*; do b+=("${d##*/}"); done
	p=(/proc/[0-9]*)
	command -v timeout >/dev/null 2>&1 && t=(timeout 10) # a dead mount must not stop the recorder for good
	# By its output, not its exit code: that is 1 when one volume of many cannot be read.
	v=$(${t[@]+"${t[@]}"} df -Pkl 2>/dev/null)
	[[ -n $v ]] || v=$(${t[@]+"${t[@]}"} df -Pk 2>/dev/null) # busybox has no -l
	{
		printf '%s\n' "$v"
		echo PIDS
		printf '%s\n' "${p[@]}"
	} | LC_ALL=C awk -v now="$UT_AT" -v blk="${b[*]}" -v page="$(getconf PAGESIZE 2>/dev/null || echo 4096)" "$LIN_AWK"
}

mac_raw() {
	{
		echo "@sys"
		sysctl -n hw.ncpu hw.memsize vm.loadavg vm.swapusage 2>/dev/null
		echo "@vm"
		vm_stat 2>/dev/null
		echo "@net"
		netstat -ibn 2>/dev/null
		echo "@tcp"
		netstat -an -p tcp 2>/dev/null
		echo "@df"
		df -Pkl 2>/dev/null
		echo "@ps"
		ps -Aceo pid=,%cpu=,rss=,comm= 2>/dev/null
	} | mac_awk
}
mac_awk() {
	LC_ALL=C awk -v now="$UT_AT" '
	function clean(s) { gsub(/[[:cntrl:]]/, "?", s); return s }
	BEGIN { OFS = "\t" }
	/^@/ { s = $0; k = 0; next }
	s == "@sys" {
		k++
		if (k == 1) nc = $1 + 0
		else if (k == 2) mem = $1
		else if (/^\{/) { print "G", "load1", $2; print "G", "load5", $3 }
		else if (/total =/) { t = $3; u = $6; sub(/M/, "", t); sub(/M/, "", u); if (t > 0) printf "G\tswap.used\t%.1f\n", 100 * u / t }
		next
	}
	s == "@vm" {
		if (/page size of/) { for (i = 1; i <= NF; i++) if ($i == "of") pg = $(i + 1) }
		v = $NF; sub(/\./, "", v)
		if (/^Pages active/ || /^Pages wired/ || /occupied by compressor/) use += v
		next
	}
	s == "@net" { if ($3 ~ /^<Link/ && $1 !~ /^(lo|gif|stf|utun|awdl|llw|bridge|anpi|ap)[0-9]/ && $1 !~ /\*$/ && NF >= 10) { n = NF == 11 ? 0 : -1; if ($(7 + n) + $(10 + n) > 0) { print "C", "net.in:" $1, $(7 + n); print "C", "net.out:" $1, $(10 + n) } } next }
	s == "@tcp" { tl++; if ($NF == "ESTABLISHED") te++; if ($NF == "TIME_WAIT") tw++; if ($NF == "CLOSE_WAIT") tc++; next }
	s == "@df" {
		if ($1 !~ /^\/dev\// || !match($0, /^.*[ ]+[0-9]+[ ]+[0-9]+[ ]+-?[0-9]+[ ]+[0-9-]+%?[ ]+/)) next
		mp = substr($0, RLENGTH + 1); n = split(substr($0, 1, RLENGTH), a, " ")
		# The parts of one APFS container share its space; Data is the one that grows.
		if (mp ~ /^\/System\/Volumes\// && mp != "/System/Volumes/Data") next
		if (mp == "/") { rt = "V" OFS "/" OFS a[n - 2] OFS a[n - 2] + a[n - 1]; next }
		if (mp == "/System/Volumes/Data") { rt = ""; mp = "/"; dn = 1 }
		print "V", clean(mp), a[n - 2], a[n - 2] + a[n - 1]
		next
	}
	s == "@ps" { np++; c = $2; sub(/,/, ".", c); cpu += c; nm = $0; sub(/^ *[0-9]+ +[0-9.,]+ +[0-9]+ +/, "", nm); print "Q", $1, c, $3, clean(nm) }
	END {
		print "T", now, "", nc + 0
		if (rt != "" && !dn) print rt
		if (np && nc > 0) { x = cpu / nc; if (x > 100) x = 100; printf "G\tcpu.busy\t%.1f\n", x }
		if (mem > 0 && pg > 0) printf "G\tmem.used\t%.1f\n", 100 * use * pg / mem
		if (tl) { print "G", "tcp.established", te + 0; print "G", "tcp.timewait", tw + 0; print "G", "tcp.closewait", tc + 0 }
		if (np) print "G", "procs", np
	}'
}

# The counters behind the performance monitor; names never translated.
# shellcheck disable=SC2016
WIN_PS='
$ErrorActionPreference = "SilentlyContinue"
[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture
$t = "`t"; $n = [Environment]::ProcessorCount
function K($s) { ("$s" -replace "[\x00-\x1f]", "?") }
$c = Get-CimInstance Win32_PerfRawData_PerfOS_Processor -Filter "Name=`"_Total`""
if ($c) { "U$t$($c.PercentUserTime * $n)$t$($c.PercentPrivilegedTime * $n)${t}0${t}0$t$($c.PercentIdleTime * $n)" }
$o = Get-CimInstance Win32_OperatingSystem
if ($o) {
	"G${t}mem.used$t" + (100 * ($o.TotalVisibleMemorySize - $o.FreePhysicalMemory) / $o.TotalVisibleMemorySize).ToString("0.0")
	"T${t}@NOW@$t" + [int64]($o.LocalDateTime - $o.LastBootUpTime).TotalSeconds + "$t$n"
}
$g = Get-CimInstance Win32_PageFileUsage | Measure-Object AllocatedBaseSize, CurrentUsage -Sum
if ($g -and $g[0].Sum -gt 0) { "G${t}swap.used$t" + (100 * $g[1].Sum / $g[0].Sum).ToString("0.0") }
Get-CimInstance Win32_LogicalDisk -Filter DriveType=3 | ? { $_.Size -gt 0 } | % { "V$t$($_.DeviceID)$t$([int64](($_.Size - $_.FreeSpace) / 1024))$t$([int64]($_.Size / 1024))" }
Get-CimInstance Win32_PerfRawData_PerfDisk_PhysicalDisk | ? { $_.Name -ne "_Total" } | % { $d = K $_.Name
	"C${t}disk.read:$d$t$($_.DiskReadBytesPersec)"; "C${t}disk.write:$d$t$($_.DiskWriteBytesPersec)"
	"B${t}disk.busy:$d$t" + [int64](($_.Timestamp_Sys100NS - $_.PercentIdleTime) / 10000) }
Get-CimInstance Win32_PerfRawData_Tcpip_NetworkInterface | ? { $_.BytesReceivedPersec + $_.BytesSentPersec -gt 0 -and $_.Name -notmatch "isatap|Teredo|6to4|Loopback" } | % { $d = K $_.Name
	"C${t}net.in:$d$t$($_.BytesReceivedPersec)"; "C${t}net.out:$d$t$($_.BytesSentPersec)" }
$s = @{}; [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpConnections() | % { $s["$($_.State)"]++ }
"G${t}tcp.established$t" + [int]$s["Established"]; "G${t}tcp.timewait$t" + [int]$s["TimeWait"]; "G${t}tcp.closewait$t" + [int]$s["CloseWait"]
$p = Get-Process; "G${t}procs$t" + $p.Count
$p | ? { $_.Id -ne 0 } | % { $x = 0; if ($_.TotalProcessorTime) { $x = $_.TotalProcessorTime.Ticks }; "P$t$($_.Id)$t$($_.Id)$t$x$t$([int64]($_.WorkingSet64 / 1024))$t$(K $_.ProcessName)" }
'
win_raw() { printf '%s\n' "${WIN_PS//@NOW@/$UT_AT}" | MSYS_NO_PATHCONV=1 ut_tmo 60 powershell.exe -NoProfile -NonInteractive -Command - 2>/dev/null | tr -d '\r'; }

raw() { # -> raw lines of this moment
	ut_now
	case $OSK in linux) lin_raw ;; macos) mac_raw ;; windows) win_raw ;; esac
}

# prev, then now -> S series value · N name cpu%(of one processor) rss(KB) count pid
# · M busy mem. A series without an older count is left out, never written as 0.
DELTA_AWK='
BEGIN { FS = "\t"; OFS = "\t" }
FILENAME == ARGV[1] {
	if ($1 == "T") { t0 = $2; m0 = $3 }
	else if ($1 == "U") for (i = 2; i <= 6; i++) u0[i] = $i
	else if ($1 == "C" || $1 == "B") c0[$1 $2] = $3
	else if ($1 == "P") p0[$2, $3] = $4
	next
}
$1 == "T" { t1 = $2; m1 = $3; nc = $4 > 0 ? $4 : 1; next }
$1 == "U" { for (i = 2; i <= 6; i++) u1[i] = $i; hu = 1; next }
$1 == "G" { print "S", $2, $3; if ($2 == "mem.used") mem = $3; if ($2 == "cpu.busy") busy = $3; next }
$1 == "V" { if ($4 > 0) printf "S\tvol:%s\t%.3f\n", $2, 100 * $3 / $4; next }
$1 == "C" || $1 == "B" { cn[++n] = $1 $2; cv[n] = $3; next }
$1 == "P" { np++; pk[np] = $2 SUBSEP $3; pt[np] = $4; pr[np] = $5; pn[np] = $6; pp[np] = $2; next }
$1 == "Q" { np++; pq[np] = $3; pr[np] = $4; pn[np] = $5; pp[np] = $2; next }
END {
	dt = (m0 != "" && m1 != "") ? m1 - m0 : t1 - t0
	# A restart, a clock that went back, or a gap of more than an hour: no rates.
	ok = t0 != "" && dt > 0 && dt <= maxgap && t1 >= t0
	if (m1 != "" && m1 < t1 - t0 - 5) ok = 0 # it started after the last sample
	if (ok && hu && (2 in u0)) {
		for (i = 2; i <= 6; i++) { d[i] = u1[i] - u0[i]; if (d[i] < 0) d[i] = 0; tot += d[i] }
		if (tot > 0) {
			busy = 100 * (d[2] + d[3] + d[5]) / tot
			printf "S\tcpu.busy\t%.1f\nS\tcpu.user\t%.1f\nS\tcpu.system\t%.1f\nS\tcpu.iowait\t%.1f\nS\tcpu.steal\t%.1f\n", busy, 100 * d[2] / tot, 100 * d[3] / tot, 100 * d[4] / tot, 100 * d[5] / tot
		}
	}
	if (ok) for (i = 1; i <= n; i++) if (cn[i] in c0) {
		x = cv[i] - c0[cn[i]]; if (x < 0) continue
		if (cn[i] ~ /^B/) { x = x / dt / 10; if (x > 100) x = 100; printf "S\t%s\t%.1f\n", substr(cn[i], 2), x }
		else printf "S\t%s\t%.0f\n", substr(cn[i], 2), x / dt
	}
	for (i = 1; i <= np; i++) {
		x = 0
		if (i in pq) x = pq[i]
		else if (tot > 0) { x = pt[i] - p0[pk[i]]; if (x < 0) x = 0; x = 100 * nc * x / tot }
		k = pn[i]; if (!(k in cnt)) nm[++nn] = k
		cnt[k]++; sc[k] += x; sr[k] += pr[i]
		if (!(k in top) || x * 1e9 + pr[i] > top[k]) { top[k] = x * 1e9 + pr[i]; tp[k] = pp[i] }
	}
	printf "M\t%s\t%s\n", busy == "" ? "" : sprintf("%.1f", busy), mem
	for (r = 1; r <= 2 * keep; r++) { # the first ones by CPU, then by memory
		b = ""; bv = -1
		for (i = 1; i <= nn; i++) { k = nm[i]; if (k in done) continue; v = r <= keep ? sc[k] : sr[k]; if (v > bv) { bv = v; b = k } }
		if (b == "") break
		if (r <= keep && bv < 0.1) { r = keep; continue }
		done[b] = 1
		printf "N\t%s\t%.1f\t%.0f\t%d\t%s\n", b, sc[b], sr[b], cnt[b], tp[b]
	}
}'
delta() { LC_ALL=C awk -v maxgap="${3:-3700}" -v keep=5 "$DELTA_AWK" "$1" "$2"; } # older-raw newer-raw [longest gap]

# --- The files in state/ ----------------------------------------------------------
# One per day (UTC), in one of three forms:
#   DAY.tsv  epoch series value            every sample, MET_RAW days
#   DAY.5m   epoch series avg min max      5 minutes, MET_FINE days
#   DAY.1h   the same per hour             MET_KEEP days
# DAY.top  epoch name cpu rss count pid    MET_FINE days; name "" = busy, mem
# prev     the counters of the last sample   last  what it came to (for --prom)
#           recorder  minutes, and the three MET_ days
# forecast hourly: mountpoint pct per-day days fit(0-100) used size
BUCKET_AWK='
BEGIN { FS = "\t"; OFS = "\t" }
$1 !~ /^[0-9]+$/ || NF < 3 || $3 !~ /^-?[0-9.]+$/ { next }
{
	b = $1 - $1 % step; k = b OFS $2
	if (!(k in n)) o[++c] = k
	lo = NF > 4 ? $4 : $3; hi = NF > 4 ? $5 : $3
	if (!(k in n) || lo + 0 < mn[k] + 0) mn[k] = lo
	if (!(k in n) || hi + 0 > mx[k] + 0) mx[k] = hi
	n[k]++; s[k] += $3
}
END { for (i = 1; i <= c; i++) { k = o[i]; printf "%s\t%.3f\t%s\t%s\n", k, s[k] / n[k], mn[k], mx[k] } }'

day_of() { # epoch -> DAY (UTC)
	dt_to_iso $(($1 / 86400))
	DAY=$DT
}

shrink() { # old-file new-file step : one day into averages; the old file goes when the new one is complete
	local -a in=("$1")
	[[ -r $2 ]] && in=("$2" "$1") # the clock went back: this day was averaged before
	LC_ALL=C awk -v step="$3" "$BUCKET_AWK" "${in[@]}" >"$2.part" && [[ -s $2.part || ! -s $1 ]] && mv -f -- "$2.part" "$2" && rm -f -- "$1" && return 0
	rm -f -- "$2.part"
	return 1
}

tidy() { # now : averages for old days, and away with what is older than kept
	# A day is as old as the number of recorded days after it, at most its age: a
	# clock that jumps ahead then costs nothing, and a long pause keeps the old days.
	local f d x today=$(($1 / 86400)) i n=0 rank=-1 last=""
	local -a all=()
	for f in "$STATE_DIR"/????-??-??.*; do [[ -e $f ]] && all[n++]=$f; done
	for ((i = n - 1; i >= 0; i--)); do
		f=${all[i]}
		x=${f##*/} d=""
		[[ ${x%%.*} == "$last" ]] || rank=$((rank + 1)) last=${x%%.*}
		dt_from_iso "${x%%.*}" && d=$((today - CIV))
		[[ -n $d ]] || continue
		((d <= rank)) || d=$rank
		case $x in
		*.tsv) ((d >= MET_RAW)) && shrink "$f" "${f%.tsv}.5m" 300 ;;
		*.5m) ((d >= MET_FINE)) && shrink "$f" "${f%.5m}.1h" 3600 ;;
		*.1h) ((d >= MET_KEEP)) && rm -f -- "$f" ;;
		*.top) ((d >= MET_FINE)) && rm -f -- "$f" ;;
		*.part) rm -f -- "$f" ;;
		esac
	done
	return 0
}

files_since() { # epoch : the day files from then on, oldest first, -> FILES
	local e=$1 t d f
	FILES=()
	ut_now
	[[ -n $FX && -r $FX/now ]] && read -r UT_AT <"$FX/now"
	for ((t = e / 86400; t <= UT_AT / 86400; t++)); do
		dt_to_iso "$t"
		for f in tsv 5m 1h; do
			d="$STATE_DIR/$DT.$f"
			[[ -r $d ]] && FILES+=("$d") # more than one only after the clock went back
		done
	done
	((${#FILES[@]}))
}

# A straight line through the hourly use of each volume. Two readings are kept
# apart from it: one drop of more than 10 points is a clean-up or a bigger disk,
# so the line starts after it; several drops are a normal rhythm, and stay in.
FIT_AWK='
BEGIN { FS = "\t"; OFS = "\t" }
$1 == "V" { used[$2] = $3; size[$2] = $4; next }
$1 !~ /^[0-9]+$/ || NF < 3 || substr($2, 1, 4) != "vol:" || $1 < from { next }
{
	m = substr($2, 5); b = int($1 / 3600)
	if (!(m in c)) { o[++no] = m; c[m] = 0 }
	if (!c[m] || bk[m, c[m]] != b) { bk[m, ++c[m]] = b; n[m, c[m]] = 0; s[m, c[m]] = 0 }
	n[m, c[m]]++; s[m, c[m]] += $3
}
END {
	for (i = 1; i <= no; i++) {
		m = o[i]; if (!(m in size)) continue # not mounted now
		drops = 0; at = 1
		for (j = 2; j <= c[m]; j++) if (s[m, j - 1] / n[m, j - 1] - s[m, j] / n[m, j] > 10) { drops++; at = j }
		if (drops != 1) at = 1
		k = sx = sy = sxx = sxy = syy = 0; x0 = bk[m, at]
		for (j = at; j <= c[m]; j++) { x = (bk[m, j] - x0) / 24; y = s[m, j] / n[m, j]; k++; sx += x; sy += y; sxx += x * x; sxy += x * y; syy += y * y }
		cur = 100 * used[m] / size[m]; span = bk[m, c[m]] - x0
		dx = k * sxx - sx * sx; dy = k * syy - sy * sy; a = dx > 0 ? (k * sxy - sx * sy) / dx : 0
		r = (dx > 0 && dy > 0) ? int(100 * (k * sxy - sx * sy) * (k * sxy - sx * sy) / dx / dy) : 0
		d = "-"
		if (span >= 24 && k >= 12) { d = a > 0.005 ? (100 - cur) / a : -1; if (d > 3650) d = -1; if (d >= 0) d = int(d) }
		printf "%s\t%.1f\t%.3f\t%s\t%d\t%.0f\t%.0f\t%d\t%s\n", m, cur, a, d, r, used[m], size[m], span, (drops == 1 ? bk[m, at] * 3600 : "-")
	}
}'
fit() { # -> mountpoint pct per-day days fit used size hours drop-at ("-" = not known; days -1 = never)
	ut_now
	[[ -n $FX && -r $FX/now ]] && read -r UT_AT <"$FX/now"
	files_since $((UT_AT - 14 * 86400)) && [[ -r $STATE_DIR/prev ]] || return 0
	LC_ALL=C awk -v from=$((UT_AT - 14 * 86400)) "$FIT_AWK" "$STATE_DIR/prev" "${FILES[@]}"
}

prom_write() { # series-file : S lines -> the text format of Prometheus, on stdout
	LC_ALL=C awk '
	BEGIN {
		FS = "\t"
		h["cpu"] = "toolbox_cpu_percent"; h["load"] = "toolbox_load"; h["mem.used"] = "toolbox_memory_used_percent"; h["swap.used"] = "toolbox_swap_used_percent"
		h["vol"] = "toolbox_volume_used_percent"; h["disk.busy"] = "toolbox_disk_busy_percent"; h["disk.read"] = "toolbox_disk_read_bytes_per_second"; h["disk.write"] = "toolbox_disk_written_bytes_per_second"
		h["net.in"] = "toolbox_network_received_bytes_per_second"; h["net.out"] = "toolbox_network_sent_bytes_per_second"; h["tcp"] = "toolbox_tcp_connections"; h["procs"] = "toolbox_processes"; h["procs.blocked"] = "toolbox_processes_blocked"
	}
	$1 == "S" {
		k = $2; lab = ""; l = ""
		if (i = index(k, ":")) { l = substr(k, i + 1); k = substr(k, 1, i - 1); lab = k == "vol" ? "mountpoint" : "device" }
		else if (k ~ /^cpu\./) { l = substr(k, 5); k = "cpu"; lab = "mode" }
		else if (k ~ /^tcp\./) { l = substr(k, 5); k = "tcp"; lab = "state" }
		else if (k ~ /^load/) { l = substr(k, 5) "m"; k = "load"; lab = "over" }
		if (!(k in h)) next
		gsub(/\\/, "\\\\", l); gsub(/"/, "\\\"", l)
		if (!(k in out)) o[++n] = k
		out[k] = out[k] h[k] (lab == "" ? "" : "{" lab "=\"" l "\"}") " " $3 "\n"
	}
	END { for (i = 1; i <= n; i++) printf "# TYPE %s gauge\n%s", h[o[i]], out[o[i]] }' "$1"
}

prom_file() { # file target : the collector must never read half a file
	prom_write "$1" >"$2.$$" && chmod 644 "$2.$$" && mv -f -- "$2.$$" "$2" && return 0
	rm -f -- "$2.$$"
	return 1
}

do_sample() { # --sample : one line per series into state/ ; quiet, 0 = written (or another one runs)
	local cur t0="" u l pf=${1:-} rc=0
	[[ -z $FX ]] || return 0
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_DT_LIB_LOADED:-} ]] || {
		echo "metrics: --sample needs lib/ from the toolbox" >&2
		return 1
	}
	(umask 077 && mkdir -p -- "$STATE_DIR") 2>/dev/null
	umask 077
	# With --prom it waits for one that runs: the file must not go stale.
	ut_lock "$STATE_DIR/lock" "$([[ -n $pf ]] && echo 20 || echo 1)" || rc=$?
	if ((rc == 1)); then # the last one still runs: skipped, not queued
		[[ -n $pf ]] || return 0
		echo "metrics: another sample still runs, $pf was not written" >&2
		return 1
	elif ((rc)); then
		echo "metrics: cannot write in $STATE_DIR" >&2
		return 1
	fi
	trap 'ut_unlock "$STATE_DIR/lock"; rm -f -- "$STATE_DIR/cur" "$STATE_DIR/out"' EXIT
	trap 'exit 130' INT TERM HUP
	cur=$STATE_DIR/cur
	[[ -r $STATE_DIR/prev ]] && while IFS=$'\t' read -r l t0 _; do [[ $l == T ]] && break; done <"$STATE_DIR/prev"
	[[ $t0 =~ ^[0-9]+$ ]] || t0=""
	ut_now
	if [[ -n $t0 ]] && ((UT_AT >= t0 && UT_AT - t0 < 2)); then # two at once: too close to tell a rate
		[[ -z $pf || ! -r $STATE_DIR/last ]] || prom_file "$STATE_DIR/last" "$pf" || return 1
		return 0
	fi
	raw >"$cur"
	u=$UT_AT
	if ! grep -q '^T' "$cur" 2>/dev/null; then
		echo "metrics: nothing could be read (or $STATE_DIR is full)" >&2
		return 1
	fi
	if [[ -r $STATE_DIR/prev ]]; then
		delta "$STATE_DIR/prev" "$cur" >"$STATE_DIR/out" || rc=1
	else delta /dev/null "$cur" >"$STATE_DIR/out" || rc=1; fi
	day_of "$u"
	# A line cut off by a full disk or a power cut must not swallow the next one:
	# hence the empty line in front.
	LC_ALL=C awk -v t="$u" 'BEGIN { FS = OFS = "\t"; print "" } $1 == "S" { print t, $2, $3 }' "$STATE_DIR/out" >>"$STATE_DIR/$DAY.tsv" || rc=1
	LC_ALL=C awk -v t="$u" 'BEGIN { FS = OFS = "\t"; print "" } $1 == "M" { print t, "", $2, $3 } $1 == "N" { print t, $2, $3, $4, $5, $6 }' "$STATE_DIR/out" >>"$STATE_DIR/$DAY.top" || rc=1
	mv -f -- "$cur" "$STATE_DIR/prev" || rc=1
	mv -f -- "$STATE_DIR/out" "$STATE_DIR/last" || rc=1
	[[ -z $pf ]] || prom_file "$STATE_DIR/last" "$pf" || rc=1
	if [[ -z $t0 ]] || ((t0 / 3600 != u / 3600)); then
		if fit >"$STATE_DIR/forecast.part"; then mv -f -- "$STATE_DIR/forecast.part" "$STATE_DIR/forecast"; else rm -f -- "$STATE_DIR/forecast.part"; fi
		tidy "$u"
	fi
	((rc == 0)) || echo "metrics: could not write everything in $STATE_DIR" >&2
	return "$rc"
}

# --- Scan -----------------------------------------------------------------------
tz_load() { # -> TZO, NOW
	local z=""
	ut_now
	NOW=$UT_AT
	[[ -n $FX ]] && {
		[[ -r $FX/now ]] && read -r NOW <"$FX/now"
		return
	}
	z=$(date +%z 2>/dev/null)
	[[ $z =~ ^([+-])([0-9][0-9])([0-9][0-9])$ ]] && TZO=$((${BASH_REMATCH[1]}(10#${BASH_REMATCH[2]} * 3600 + 10#${BASH_REMATCH[3]} * 60)))
}
stamp() { # epoch -> STAMP "2026-12-29 03:12", HM "03:12" (local time)
	local t=$(($1 + TZO))
	dt_to_iso $((t / 86400))
	printf -v HM '%02d:%02d' $((t % 86400 / 3600)) $((t % 3600 / 60))
	STAMP="$DT $HM"
}
ago() { # seconds -> AGO
	local s=$1
	if ((s < 120)); then AGO="${s}s"; elif ((s < 7200)); then AGO="$((s / 60)) min"; elif ((s < 172800)); then AGO="$((s / 3600)) h"; else AGO="$((s / 86400)) days"; fi
}

# What a series is called, and how its numbers read; shared by the two programs
# below. ord() sorts, lbl() names, val() writes a number with its unit.
NAMES_AWK='
function ord(k,  p) {
	p = "cpu.busy cpu.user cpu.system cpu.iowait cpu.steal load1 load5 procs procs.blocked mem.used swap.used vol: disk.busy: disk.read: disk.write: net.in: net.out: tcp."
	k = k ~ /:/ ? substr(k, 1, index(k, ":")) : (k ~ /^tcp/ ? "tcp." : k)
	return 1000 + index(p, k)
}
function grp(k) {
	if (k ~ /^(cpu|load|procs)/) return "PROCESSOR"
	if (k ~ /^(mem|swap)/) return "MEMORY"
	if (k ~ /^vol/) return "VOLUMES"
	if (k ~ /^disk/) return "DISKS"
	if (k ~ /^net/) return "NETWORK"
	return "TCP CONNECTIONS"
}
function lbl(k,  t) {
	if (k == "cpu.busy") return "CPU busy"
	if (k == "cpu.user") return "CPU user programs"
	if (k == "cpu.system") return "CPU system"
	if (k == "cpu.iowait") return "CPU waiting for disk"
	if (k == "cpu.steal") return "CPU taken by the host"
	if (k == "load1") return "Load, 1 min"
	if (k == "load5") return "Load, 5 min"
	if (k == "procs") return "Processes"
	if (k == "procs.blocked") return "Processes blocked"
	if (k == "mem.used") return "Memory used"
	if (k == "swap.used") return "Swap used"
	if (k ~ /^tcp\./) return substr(k, 5)
	t = substr(k, index(k, ":") + 1)
	if (k ~ /^disk.busy/) return t " busy"
	if (k ~ /^disk.read/) return t " read"
	if (k ~ /^disk.write/) return t " written"
	if (k ~ /^net.in/) return t " received"
	if (k ~ /^net.out/) return t " sent"
	return t
}
function pct(k) { return k ~ /^(cpu|mem|swap|vol|disk.busy)/ }
function val(k, v,  u) {
	if (pct(k)) return sprintf(v >= 10 ? "%.0f%%" : "%.1f%%", v)
	if (k ~ /^(disk|net)/) {
		u = "B"
		if (v >= 1000) { v /= 1024; u = "K" }
		if (v >= 1000) { v /= 1024; u = "M" }
		if (v >= 1000) { v /= 1024; u = "G" }
		return sprintf(v >= 10 || u == "B" ? "%.0f%s/s" : "%.1f%s/s", v, u)
	}
	if (k ~ /^load/) return sprintf("%.2f", v)
	return sprintf(v >= 10 || v == int(v) ? "%.0f" : "%.1f", v)
}
function code(k, v) { # of a value that lasts
	if (k ~ /^vol/) return v >= 95 ? "r" : v >= 85 ? "y" : "g"
	if (k == "cpu.busy" || k == "mem.used" || k ~ /^disk.busy/) return v >= 95 ? "r" : v >= 80 ? "y" : "g"
	if (k == "swap.used") return v >= 90 ? "r" : v >= 60 ? "y" : "g"
	if (k == "cpu.steal") return v >= 10 ? "r" : v >= 4 ? "y" : "g"
	if (k == "cpu.iowait") return v >= 40 ? "r" : v >= 20 ? "y" : "g"
	return "d"
}
function field(s) { gsub(/[|;]/, "!", s); return s }
function at(t,  s, z, era, doe, yoe, doy, mp) { # local time: "Mon 12-29 03:12"
	t += tzo; s = t % 86400; z = int(t / 86400); wd = substr("ThuFriSatSunMonTueWed", 3 * (z % 7) + 1, 3)
	z += 719468; era = int(z / 146097); doe = z - era * 146097
	yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
	yr = yoe + era * 400
	doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100)); mp = int((5 * doy + 2) / 153)
	if (mp >= 10) yr++
	return sprintf("%s %02d-%02d %02d:%02d", wd, mp < 10 ? mp + 3 : mp - 9, doy - int((153 * mp + 2) / 5) + 1, int(s / 3600), int(s % 3600 / 60))
}'

# The three windows from one reading of the files: single samples for a day,
# 5 minutes for a week, hours for a month. Sorted by value, so that 95 of 100
# readings lie below the 95th percentile found by counting.
SPLIT_AWK='
BEGIN { FS = OFS = "\t" }
$1 !~ /^[0-9]+$/ || NF < 3 || $3 !~ /^-?[0-9.]+$/ || $1 > now + 300 { next }
{
	lo = NF > 4 ? $4 : $3; hi = NF > 4 ? $5 : $3
	if ($1 >= now - 86400) print 1, $2, $3, lo, hi, $1
	if ($1 >= now - 604800) add(2, 300)
	if ($1 >= now - 2592000) add(3, 3600)
	if ($1 >= now - sus) { if ($2 == "cpu.busy") { sc += $3; ns++ } if ($2 == "mem.used") { sm += $3; nm++ } if ($2 == "cpu.steal") ss += $3 }
	if ($2 == "procs") { last = $1; if ($1 >= now - 86400) np++ }
}
function add(w, step,  k) {
	k = w OFS $2 OFS ($1 - $1 % step)
	if (!(k in n)) { mn[k] = lo; mx[k] = hi }
	if (lo + 0 < mn[k] + 0) mn[k] = lo
	if (hi + 0 > mx[k] + 0) mx[k] = hi
	n[k]++; s[k] += $3
}
END {
	for (k in n) { split(k, a, OFS); print a[1], a[2], sprintf("%.3f", s[k] / n[k]), mn[k], mx[k], a[3] }
	print 0, "samples", np + 0; print 0, "last", last
	if (ns) { print 0, "nsus", ns; print 0, "cpu", int(sc / ns + 0.5); print 0, "mem", int((nm ? sm / nm : 0) + 0.5); print 0, "steal", int(ss / ns + 0.5) }
}'
STAT_AWK='
BEGIN { FS = "\t"; W[1] = 86400; W[2] = 604800; W[3] = 2592000 }
function flush(  i, p, sp, m, x) {
	if (key == "") return
	p = v[int((n * 95 + 99) / 100)]; m = 0
	for (i = 0; i < 48; i++) if (c[i] && s[i] / c[i] > m) m = s[i] / c[i]
	for (i = 0; i < 48; i++) { x = c[i] ? (m > 0 ? int(1000 * s[i] / c[i] / m + 0.5) : 0) : "-"; sp = sp (i ? " " : "") x }
	printf "%d\t%d\t%s\tY|%d|series|%s|%s|%s|%s|%s;%s;%s;%s;%s;%s;%d;%s;%s|now %s, 95%% of the time below %s, highest %s (%s)\n", w, ord(ser), field(lbl(ser)), w, field(lbl(ser)), field(ser), val(ser, sum / n), code(ser, sum / n), val(ser, mi), val(ser, sum / n), val(ser, p), val(ser, ma), at(mt), val(ser, lv), n, val(ser, m), sp, val(ser, lv), val(ser, p), val(ser, ma), at(mt)
	m = w SUBSEP grp(ser)
	if (!(m in go) || ord(ser) < go[m]) go[m] = ord(ser)
}
$1 == 0 { printf "0\t0\t\tF|%s|%s\n", $2, $3; next }
{
	if ($1 OFS $2 != key) { flush(); key = $1 OFS $2; w = $1; ser = $2; n = 0; sum = 0; mi = $4; ma = $5; mt = $6; lt = 0; for (i = 0; i < 48; i++) c[i] = s[i] = 0 }
	v[++n] = $3; sum += $3
	if ($4 + 0 < mi + 0) mi = $4
	if ($5 + 0 > ma + 0) { ma = $5; mt = $6 }
	if ($6 + 0 >= lt + 0) { lt = $6; lv = $3 }
	i = int(($6 - (now - W[w])) * 48 / W[w]); if (i > 47) i = 47; if (i < 0) i = 0
	c[i]++; s[i] += $3
}
END {
	flush()
	for (k in go) { split(k, a, SUBSEP); printf "%d\t%d\t\tY|%d|group|%s|||h||\n", a[1], go[k], a[1], a[2] }
}'

sus_min() { # -> SUS, minutes to look at: MET_SUSTAIN, or room for three samples
	local n=""
	[[ -r $STATE_DIR/recorder ]] && read -r n _ <"$STATE_DIR/recorder"
	[[ $n =~ ^[0-9]{1,3}$ ]] || n=1
	SUS=$((n * 3 > MET_SUSTAIN ? n * 3 : MET_SUSTAIN))
}

history() { # -> rows of DAY, WEEK and MONTH, and the facts
	files_since $((NOW - 30 * 86400)) || return 0
	sus_min
	LC_ALL=C awk -v now="$NOW" -v sus=$((SUS * 60 + 30)) "$SPLIT_AWK" "${FILES[@]}" |
		LC_ALL=C sort -t "$(printf '\t')" -k1,1n -k2,2 -k3,3n |
		LC_ALL=C awk -v now="$NOW" -v tzo="$TZO" "$NAMES_AWK$STAT_AWK" |
		LC_ALL=C sort -t "$(printf '\t')" -k1,1n -k2,2n -k3,3 | cut -f4-
}

now_rows() { # the NOW sheet: two readings a second apart; on Windows, where one costs seconds, against the last sample when it is young
	local t0="" l
	if [[ -n $FX ]]; then
		[[ -r $FX/raw1 && -r $FX/raw2 ]] || return 0
		cp "$FX/raw1" "$TD/a" && cp "$FX/raw2" "$TD/b"
	else
		if [[ $OSK == windows && -r $STATE_DIR/prev ]]; then
			while IFS=$'\t' read -r l t0 _; do [[ $l == T ]] && break; done <"$STATE_DIR/prev"
			if [[ $t0 =~ ^[0-9]+$ ]] && ((NOW - t0 > 5 && NOW - t0 < 900)); then cp "$STATE_DIR/prev" "$TD/a" 2>/dev/null; fi
		fi
		[[ -s $TD/a ]] || {
			raw >"$TD/a"
			sleep 1
		}
		raw >"$TD/b"
	fi
	if ! grep -q '^T' "$TD/b" 2>/dev/null; then
		rw_row 0 none "This machine" "" "not readable" r "" "the system did not answer (awk, /proc or PowerShell)"
		return
	fi
	delta "$TD/a" "$TD/b" | LC_ALL=C awk -v tzo="$TZO" "$NAMES_AWK"'
		BEGIN { FS = "\t" }
		$1 == "S" { printf "%d\t1\t%s\tY|0|now|%s|%s|%s|%s||\n", ord($2), field(lbl($2)), field(lbl($2)), field($2), val($2, $3), code($2, $3); if (!(grp($2) in g) || ord($2) < g[grp($2)]) g[grp($2)] = ord($2) }
		$1 == "N" { printf "%d\t%d\t\tY|0|proc|%s|%s|%.0f%%|%s||%.0fM of memory%s\n", ord("vol:") - 1, 100 + ++n, field($2), $6, $3, ($3 >= 90 ? "y" : "d"), $4 / 1024, ($5 > 1 ? " · " $5 " processes" : " · PID " $6) }
		END { for (k in g) printf "%d\t0\t\tY|0|group|%s|||h||\n", g[k], k; if (n) printf "%d\t0\t\tY|0|group|BUSIEST PROGRAMS (%% OF ONE PROCESSOR)|||h||\n", ord("vol:") - 1 }' |
		LC_ALL=C sort -t "$(printf '\t')" -k1,1n -k2,2n -k3,3 | cut -f4-
}

hum_kb() { # KB -> V
	local k=$1 u=K
	((k >= 10240)) && k=$((k / 1024)) u=M
	((k >= 10240)) && k=$((k / 1024)) u=G
	((k >= 10240)) && k=$((k / 1024)) u=T
	V=$k$u
}

forecast_rows() {
	local m pct per days r used size span drop val c note cap="" n=0 x
	while IFS=$'\t' read -r m pct per days r used size span drop; do
		[[ -n $m ]] || continue
		n=$((n + 1))
		hum_kb "$used"
		cap="$V of "
		hum_kb "$size"
		cap+=$V
		c=g note=""
		x=${pct%%.*}
		if ((x >= 100 || (x == 99 && 10#${pct##*.} >= 5))) && [[ $OSK != macos || $m == / ]]; then # a mounted .dmg is always full
			val="full now" c=r
			rw_chk crit disk "$m is full"
		elif [[ $days == - ]]; then
			val="too early" c=d note="needs a day of samples, has $span h"
		elif ((days < 0)); then
			val="not filling up"
		else
			val="full in $days days"
			((days == 0)) && val="full today"
			((days == 1)) && val="full in a day"
			((days > 365)) && val="over a year"
			if ((r >= 50)); then
				((days <= MET_FULL_WARN)) && c=y
				((days <= MET_FULL_CRIT)) && c=r
			else note="uneven, so a rough guess"; fi
			if ((r >= 50 && days <= MET_FULL_CRIT)); then
				rw_chk crit disk "$m is full in $days days at this rate ($pct% now)"
			elif ((r >= 50 && days <= MET_FULL_WARN)); then rw_chk warn disk "$m is full in $days days at this rate ($pct% now)"; fi
		fi
		[[ $days != - && $val != "full now" ]] && rw_chk ok disk "$m: $val"
		if [[ $drop != - ]]; then
			stamp "$drop"
			note+="${note:+ · }counted since $STAMP, when it fell by more than 10 points"
		fi
		rw_row 4 fit "$m" "$pct" "$val" "$c" "$cap;$per;$r;$span;$days" "$note"
	done < <(fit)
	((n)) || rw_row 4 none "Nothing recorded" "" "" d "" "the forecast needs a day of samples: t on RECORDER switches it on"
}

TOP_AWK='
BEGIN { FS = "\t" }
$1 !~ /^[0-9]+$/ || $1 < now - 86400 || $1 > now + 300 { next }
NF == 4 && $2 == "" { cur = $1; h = int($1 / 3600); keep = 0; if ($3 != "" && (!(h in b) || $3 + 0 > b[h] + 0)) { b[h] = $3; t[h] = $1; m[h] = $4; nt[h] = ""; c[h] = 0; keep = 1 } next }
NF >= 6 && $1 == cur && keep && $3 >= 1 && c[h] < 4 { c[h]++; nt[h] = nt[h] (nt[h] == "" ? "" : ", ") field($2) " " sprintf("%.0f%%", $3) }
END { for (x = int(now / 3600); x >= int(now / 3600) - 24; x--) if (x in b) printf "Y|5|minute|%s|%s|%s|%s|%s|%s\n", at(t[x]), t[x], val("cpu.busy", b[x]), code("cpu.busy", b[x]), m[x], nt[x] == "" ? "nothing above 1%" : nt[x] }'

top_files() { # epoch from, to -> FILES
	local t
	FILES=()
	for ((t = $1 / 86400; t <= $2 / 86400; t++)); do
		dt_to_iso "$t"
		[[ -r $STATE_DIR/$DT.top ]] && FILES+=("$STATE_DIR/$DT.top")
	done
	((${#FILES[@]}))
}

proc_rows() {
	local o=""
	top_files $((NOW - 86400)) "$NOW" && o=$(LC_ALL=C awk -v now="$NOW" -v tzo="$TZO" "$NAMES_AWK$TOP_AWK" "${FILES[@]}")
	if [[ -n $o ]]; then
		rw_grp 5 "BUSIEST MINUTE OF EACH HOUR"
		printf '%s\n' "$o"
	else rw_row 5 none "Nothing recorded" "" "" d "" "it needs two samples: t on RECORDER switches the recorder on"; fi
}

recorder_rows() {
	local every="" st="" f old="" n=0 last="" l kb=0 x
	[[ -r $STATE_DIR/recorder ]] && read -r every _ <"$STATE_DIR/recorder"
	[[ $every =~ ^[0-9]+$ ]] || every=""
	if [[ -n $FX ]]; then st=${every:+on}; else
		sc_state "$MET_TAG"
		st=$SC_ST
	fi
	rw_fact rec "$st"
	rw_fact every "$every"
	case $st in
	on) rw_row 6 rec Recorder on on g "$every" "every ${every:-?} minute$([[ $every == 1 ]] || echo s) · t switches it off, e changes how often" ;;
	na) rw_row 6 rec Recorder na "no scheduler" r "" "no crontab and no Task Scheduler here: run --sample from what you have" ;;
	*) rw_row 6 rec Recorder off off y "" "t records CPU, memory, disks and network from now on, in state/ next to this tool" ;;
	esac
	if [[ -r $STATE_DIR/prev ]]; then
		while IFS=$'\t' read -r l last _; do [[ $l == T ]] && break; done <"$STATE_DIR/prev"
	fi
	if [[ $last =~ ^[0-9]+$ ]]; then
		stamp "$last"
		ago $((NOW - last))
		rw_fact age $((NOW - last))
		x=g
		[[ $st == on && -n $every ]] && ((NOW - last > every * 180 + 60)) && x=r
		rw_row 6 none "Last sample" "" "$AGO ago" "$x" "" "$STAMP"
	fi
	for f in "$STATE_DIR"/????-??-??.*; do
		[[ -r $f ]] || continue
		n=$((n + 1))
		x=${f##*/}
		[[ -z $old || ${x%%.*} < $old ]] && old=${x%%.*}
	done
	if ((n)); then
		kb=$(du -sk "$STATE_DIR" 2>/dev/null)
		kb=${kb%%[!0-9]*}
		hum_kb "${kb:-0}"
		rw_row 6 none "Kept so far" "" "$V" d "" "$n files since $old, in $STATE_DIR"
	fi
	rw_row 6 none "Kept at most" "" "$MET_KEEP days" d "" "every sample for $MET_RAW days, 5-minute averages for $MET_FINE, then hours; programs for $MET_FINE days"
	rw_grp 6 "TAKE IT ELSEWHERE"
	rw_row 6 csv "CSV" "" "export" d "" "for a spreadsheet: x, or --csv SERIES RANGE"
	rw_row 6 prom "Prometheus" "" "show" d "" "text format for the node exporter: --prom FILE, or --sample --prom FILE from cron"
}

scan_job() { # -> scan lines on stdout
	[[ -n ${_DT_LIB_LOADED:-} && -n ${_UT_LIB_LOADED:-} && -n ${_SC_LIB_LOADED:-} ]] || return 1
	TD=$(mktemp -d "${TMPDIR:-/tmp}/metrics.XXXXXX") || return 1
	# shellcheck disable=SC2064
	trap "rm -rf -- '$TD'" EXIT
	trap 'exit 130' INT TERM HUP
	tz_load
	history >"$TD/hist" &
	now_rows
	wait
	if [[ -s $TD/hist ]]; then cat "$TD/hist"; else
		rw_row 1 none "Nothing recorded" "" "" d "" "t on RECORDER switches the recorder on"
		rw_row 2 none "Nothing recorded" "" "" d "" "t on RECORDER switches the recorder on"
		rw_row 3 none "Nothing recorded" "" "" d "" "t on RECORDER switches the recorder on"
	fi
	forecast_rows
	proc_rows
	recorder_rows
	rm -rf -- "$TD"
	return 0
}

scan_apply() { rw_apply; } # stdin: scan_job output

start_scan() { # [toast when finished]
	SCAN_MSG=${1:-}
	JOB=scan
	BUSY_MSG="measuring…"
	((UI_ACTIVE)) && render # paint before forking
	bg_start scan_job && return 0
	JOB=""
	toast "could not start the scan (no temporary folder)" "$RE"
}

job_collect() { # apply a finished scan; 0 when the screen changed
	bg_busy || return 1
	local rc=0
	bg_poll || rc=$?
	((rc == 1)) && return 1
	JOB=""
	if ((rc == 0)) && scan_apply <"$BG_OUT"; then
		build_list
		[[ -n $SCAN_MSG ]] && toast "$SCAN_MSG" "$GR"
	else
		LOADED=1
		build_list
		toast "could not read this machine — press r to retry" "$RE"
	fi
	return 0
}

# --- Rows ---------------------------------------------------------------------
sheet_columns() {
	case $SHEET in
	1 | 2 | 3) COLH=(WHAT AVERAGE "" 95%:9:r MAX:9:r "WHEN:16") ;;
	4) COLH=(VOLUME FORECAST "" USED%:7:r "PER DAY:10:r" NOTE:60) ;;
	5) COLH=(WHEN "CPU BUSY" "" MEM%:5:r "WHAT RAN:60") ;;
	*) COLH=(WHAT VALUE "" NOTE:60) ;;
	esac
}
row_cols() { # item index -> ROWC
	local a b c d e f
	case ${Y_KIND[$1]} in
	series)
		IFS=';' read -r a b c d e f <<<"${Y_X[$1]}"
		ROWC=("$c" "$d" "$e")
		;;
	fit)
		IFS=';' read -r a b c <<<"${Y_X[$1]}"
		ROWC=("${Y_ARG[$1]}%" "$b%" "${Y_NOTE[$1]}")
		[[ ${Y_VAL[$1]} == "too early" ]] && ROWC[1]=""
		;;
	minute) ROWC=("${Y_X[$1]%%.*}%" "${Y_NOTE[$1]}") ;;
	*) case $SHEET in 1 | 2 | 3) ROWC=("" "" "") ;; 4) ROWC=("" "" "${Y_NOTE[$1]}") ;; 5) ROWC=("" "${Y_NOTE[$1]}") ;; *) ROWC=("${Y_NOTE[$1]}") ;; esac ;;
	esac
}

build_list() { rw_list; }

prim_label() {
	PRIM=raw
	sel_gi || return 0
	case ${Y_KIND[$GI]} in
	series) PRIM="every value" ;;
	minute) PRIM="what ran" ;;
	rec) PRIM="on / off" ;;
	csv) PRIM=export ;;
	prom) PRIM=show ;;
	*) PRIM="" ;;
	esac
}

thin() { # "48 values" width -> THIN: neighbours averaged until it fits; "-" only where all are missing
	local -a v
	local i j n k s c
	read -r -a v <<<"$1"
	n=${#v[@]} k=1
	while ((k < n && n / k > $2)); do k=$((k + 1)); done
	THIN=""
	for ((i = 0; i < n; i += k)); do
		s=0 c=0
		for ((j = i; j < i + k && j < n; j++)); do [[ ${v[j]} == - ]] || s=$((s + v[j])) c=$((c + 1)); done
		if ((c)); then THIN+="$((s / c)) "; else THIN+="- "; fi
	done
	THIN=${THIN% }
}

build_details() { # [visible rows]
	local i a b c d e f n top sp line left right
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		if ((! LOADED)); then
			det_head reading
			dl_wrap "$DI" "measuring for a second…"
		elif [[ -n $QUERY ]]; then
			det_head "no match"
			dl_wrap "$TX" "Nothing matches “${QUERY}”. Esc clears the search."
		else
			det_head "nothing here"
			dl_wrap "$TX" "Nothing was recorded for this."
		fi
		return
	fi
	i=$GI
	det_head "${Y_KEY[$i]}"
	case ${Y_KIND[$i]} in
	series)
		IFS=';' read -r a b c d e f n top sp <<<"${Y_X[$i]}"
		thin "$sp" "$DET_W"
		read -r -a sp <<<"$THIN"
		spark_to line "${#sp[@]}" "$THIN"
		DL+=("" "$line")
		case $SHEET in 1) left="24 h ago" ;; 2) left="7 days ago" ;; *) left="30 days ago" ;; esac
		right=now
		printf -v a '%*s' $((${#sp[@]} - ${#left} - 3 > 1 ? ${#sp[@]} - ${#left} - 3 : 1)) ""
		DL+=("${DI}$left$a$right${R}" "")
		IFS=';' read -r a _ <<<"${Y_X[$i]}"
		det_field highest "$top (average of a bar)"
		det_field now "$f"
		det_field average "$b"
		det_field lowest "$a"
		det_field "95% of" "the time below $c"
		det_field peak "$d, $e"
		det_field readings "$n"
		[[ " $sp $THIN " == *" - "* ]] && dl_wrap "$DI" "· = nothing was recorded then"
		;;
	fit)
		IFS=';' read -r a b c d e <<<"${Y_X[$i]}"
		det_state "${Y_CODE[$i]}" "${Y_VAL[$i]}"
		det_meter_row used "${Y_ARG[$i]%%.*}" "${Y_ARG[$i]}% of ${a#* of }"
		det_field used "$a"
		if [[ $e != - ]]; then
			det_field "per day" "$b points"
			det_field "how sure" "$c% of the changes fit a straight line"
		fi
		det_field "based on" "$d hours, at most 14 days"
		[[ -n ${Y_NOTE[$i]} ]] && dl_wrap "$TX" "${Y_NOTE[$i]}"
		;;
	minute)
		det_field "CPU busy" "${Y_VAL[$i]}"
		det_field memory "${Y_X[$i]}%"
		dl_wrap "$TX" "${Y_NOTE[$i]}"
		dl_wrap "$DI" "Percent of one processor. A program that started and ended between two samples is not listed."
		;;
	*)
		[[ -n ${Y_VAL[$i]} ]] && det_state "${Y_CODE[$i]}" "${Y_VAL[$i]}"
		[[ -n ${Y_NOTE[$i]} ]] && dl_wrap "$TX" "${Y_NOTE[$i]}"
		;;
	esac
	cta_mark
	prim_label
	[[ -n $PRIM ]] && dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" "$PRIM"
	case $SHEET in
	6) dl_keys "t|on / off" "e|how often" "x|export CSV" ;;
	5) dl_keys "T|another time" ;;
	*) dl_keys "T|what ran at a time" "x|export CSV" ;;
	esac
	det_trim "${1:-0}"
}

sheet_keys() {
	case $SHEET in
	1 | 2 | 3) KK=("T|what ran at" "x|export") ;;
	5) KK=("T|at a time") ;;
	6) KK=("t|on/off" "e|how often" "x|export") ;;
	*) KK=("T|what ran at") ;;
	esac
}

sheet_legend() {
	ST_C="  ${GR}●${R}${DI} fine  ${R}${YE}●${R}${DI} high  ${R}${RE}●${R}${DI} too high${R}"
	ST_P="  ● fine  ● high  ● too high"
}
sheet_counts() { CNP="$((COUNT - NHEAD)) shown"; }

header_right2() { # cols -> H2 / H2P
	local c=$DI
	if ((! LOADED)); then
		H2P=measuring
	elif [[ $F_rec != on ]]; then
		H2P="recorder off" c=$YE
	elif [[ -n $F_age && -n $F_every ]] && ((F_age > F_every * 180 + 60)); then
		H2P="recorder stopped" c=$RE
	else H2P="recording every $F_every min"; fi
	H2="$c$H2P$R"
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((! LOADED)); then
		EMSG="measuring…"
	else EMSG="nothing here"; fi
}

on_return() { start_scan; }
render() { sheet_render; }

cmd_label() { # cmd… -> SHOWN, as the user would type it
	local w
	SHOWN=""
	case $1 in
	sc_cron_put) SHOWN="crontab: add the line  $3 $4 # $2" && return ;;
	sc_win_put)
		w="/TN $2 /TR $3"
		shift 3
		SHOWN="schtasks /Create /F $* $w"
		return
		;;
	sc_remove)
		sc_backend
		if [[ $SC_BE == schtasks ]]; then SHOWN="schtasks /Delete /F /TN $2"; else SHOWN="crontab: remove the line ending in  # $2"; fi
		return
		;;
	esac
	for w; do
		case $w in
		"" | *[[:space:]\"\'\$\>\<\|\;\&\*]*) SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
		*) SHOWN+="$w " ;;
		esac
	done
	SHOWN=${SHOWN% }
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
		"${B}← →${R}${DI} / ${R}${B}1-7${R}      switch the sheet"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      what the row offers"
		"${B}/${R}              search · ${B}r${R} measure again"
		""
		"${A}recorder${R}       ${B}t${R} on / off ${DI}·${R} ${B}e${R} how often"
		"${A}look back${R}      ${B}T${R} what was running at a time"
		"${A}export${R}         ${B}x${R} CSV for a spreadsheet"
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

# --- The recorder ---------------------------------------------------------------
every_ok() { [[ $1 =~ ^(1|2|5|10|15|30)$ ]]; }

rec_on() { # minutes : 0 = the scheduler runs --sample from now on
	local n=$1 cron="*/$1 * * * *"
	((n == 1)) && cron="* * * * *"
	gate "record every $n min" || return 1
	(umask 077 && mkdir -p -- "$STATE_DIR") 2>/dev/null
	[[ -w $STATE_DIR ]] || {
		say "${RE}$STATE_DIR cannot be written.${R}"
		return 1
	}
	sc_backend
	case $SC_BE in
	crontab)
		sc_cmd "$SELF_ABS" --sample
		if [[ -n ${MET_STATE:-} ]]; then
			sc_sq "$STATE_DIR"
			SC_CRON="MET_STATE=$SC_SQ $SC_CRON"
		fi
		if [[ $SC_CRON == *[%$'\n']* ]]; then # cron would end the command there
			say "${RE}The path of this folder has a %: cron cannot run it.${R}"
			return 1
		fi
		run_shown sc_cron_put "$MET_TAG" "$cron" "$SC_CRON >/dev/null 2>&1" || return 1
		;;
	schtasks)
		if [[ -n ${MET_STATE:-} ]]; then
			say "${RE}Task Scheduler cannot pass MET_STATE on: start without it.${R}"
			return 1
		fi
		SC_WIN_MAX=230 # conhost.exe goes in front
		sc_win_tr "$STATE_DIR/sched-sample.sh" "written by the metrics tool for its Task Scheduler entry" "$SELF_ABS" --sample || return 1
		# Without a window: one would open on the desktop at every sample.
		run_shown sc_win_put "$MET_TAG" "conhost.exe --headless $SC_WIN" /SC MINUTE /MO "$n" || return 1
		;;
	*)
		say "${RE}No crontab and no Task Scheduler here. Run this from what you have: $SELF_ABS --sample${R}"
		return 1
		;;
	esac
	printf '%s %s %s %s\n' "$n" "$MET_RAW" "$MET_FINE" "$MET_KEEP" >"$STATE_DIR/recorder"
}

do_record() { # [on|off [minutes]] : t, or the verbs
	local on=${1:-} n=${2:-} def=1
	action_busy && return
	if [[ $OSK == other ]]; then
		toast "Linux, macOS and Windows only" "$YE"
		return
	fi
	[[ $OSK == windows ]] && def=5 # one reading costs PowerShell a few seconds
	if [[ -z $on ]]; then
		on=on
		[[ $F_rec == on ]] && on=off
	fi
	if [[ $on == off ]]; then
		term_open "Switch the recorder off"
		if [[ $F_rec != on ]]; then
			term_close "it is not on" "$YE"
			return
		fi
		sc_where "$MET_TAG"
		say "It runs from $SC_WHERE. What was recorded stays in $STATE_DIR."
		confirm_yes "  Switch it off? [y/N] " || {
			term_close "unchanged"
			return
		}
		gate "switch the recorder off" || {
			term_close "unchanged"
			return
		}
		if run_shown sc_remove "$MET_TAG"; then
			rm -f -- "$STATE_DIR/recorder" "$STATE_DIR/sched-sample.sh"
			term_close "the recorder is off" "$GR"
		else term_close "it is still on" "$RE"; fi
		return
	fi
	term_open "Record what this machine does"
	[[ -n $n || ! $F_every =~ ^[0-9]+$ ]] || n=$F_every
	n=${n:-$def}
	if ! every_ok "$n"; then
		term_close "every 1, 2, 5, 10, 15 or 30 minutes" "$YE"
		return
	fi
	if ((! CLI_ON)); then
		form_new
		form_add n "every" pick "$n" "minutes between two samples" "1|2|5|10|15|30"
		form_note "It keeps CPU, memory, disks, network and the names of the busiest programs, never their arguments. At one sample a minute that is about 25 MB; old days shrink to averages."
		form_run Next || {
			term_close "unchanged"
			return
		}
	fi
	sc_where "$MET_TAG"
	say "It runs from $SC_WHERE and writes to $STATE_DIR."
	confirm_yes "  Record every $n minute$( ((n == 1)) || printf s)? [y/N] " || {
		term_close "unchanged"
		return
	}
	if rec_on "$n"; then
		say "${DI}first sample…${R}"
		if bash "$SELF_ABS" --sample; then term_close "recording every $n min" "$GR"; else term_close "scheduled, but the first sample failed" "$RE"; fi
	else term_close "nothing was switched on" "$RE"; fi
}

# --- What was running -------------------------------------------------------------
when_of() { # "03:12" "yesterday 03:12" "2026-12-29 03:12" "-2h" -> WHEN (epoch) ; 1 = not a time
	local t=$1 d h m today
	WHEN=""
	today=$(((NOW + TZO) / 86400))
	if [[ $t =~ ^-([0-9]{1,4})(m|min|h|d)$ ]]; then
		h=$((10#${BASH_REMATCH[1]}))
		case ${BASH_REMATCH[2]} in h) h=$((h * 60)) ;; d) h=$((h * 1440)) ;; esac
		WHEN=$((NOW - h * 60))
		return 0
	fi
	[[ $t =~ ^((yesterday|today|[0-9]{4}-[0-9]{2}-[0-9]{2})[[:space:]T]+)?([0-9]{1,2}):([0-9]{2})$ ]] || return 1
	d=${BASH_REMATCH[2]} h=$((10#${BASH_REMATCH[3]})) m=$((10#${BASH_REMATCH[4]}))
	((h < 24 && m < 60)) || return 1
	case $d in
	"" | today) CIV=$today ;;
	yesterday) CIV=$((today - 1)) ;;
	*) dt_from_iso "$d" || return 1 ;;
	esac
	WHEN=$((CIV * 86400 + h * 3600 + m * 60 - TZO))
	# A time alone is the last one that has passed.
	[[ -z $d ]] && ((WHEN > NOW)) && WHEN=$((WHEN - 86400))
	return 0
}

show_top() { # epoch : the sample nearest to it ; 1 = none within 10 minutes (or two intervals)
	local at="" l near=600
	[[ $F_every =~ ^[0-9]+$ ]] && ((F_every * 120 > near)) && near=$((F_every * 120))
	stamp "$1"
	if top_files $(($1 - near)) $(($1 + near)); then
		at=$(LC_ALL=C awk -F '\t' -v w="$1" -v near="$near" 'NF == 4 && $2 == "" && $1 ~ /^[0-9]+$/ { d = $1 - w; if (d < 0) d = -d; if (d <= near && (b == "" || d < b)) { b = d; t = $1 } } END { print t }' "${FILES[@]}")
	fi
	if [[ -z $at ]]; then
		printf 'Nothing was recorded around %s. Programs are kept for %s days.\n' "$STAMP" "$MET_FINE"
		return 1
	fi
	stamp "$at"
	LC_ALL=C awk -F '\t' -v t="$at" -v st="$STAMP" '
		$1 != t { next }
		NF == 4 && $2 == "" { printf "%s   CPU busy %s   memory %s\n\n%-28s %10s %10s %6s  %s\n", st, $3 == "" ? "?" : $3 "%", $4 == "" ? "?" : $4 "%", "PROGRAM", "CPU", "MEMORY", "COUNT", "PID (the busiest one)"; next }
		NF >= 6 { printf "%-28s %9.1f%% %8.0f M %6d  %s\n", $2, $3, $4 / 1024, $5, $6 }
		END { print "\nCPU in percent of one processor, since the sample before. Only the busiest and the largest are kept." }' "${FILES[@]}"
}

f_when() {
	when_of "$at" && return 0
	form_bad at "03:12, yesterday 03:12, 2026-12-29 03:12 or -2h"
	return 1
}
do_when() { # [epoch] : T, or Enter on a minute
	local at="" WHEN=${1:-}
	action_busy && return
	tz_load
	term_open "What was running"
	if [[ -z $WHEN ]]; then
		form_new
		form_add at "at" text "" "03:12, yesterday 03:12, 2026-12-29 03:12 or -2h"
		form_run Show f_when || {
			term_close ""
			return
		}
	fi
	page show_top "$WHEN"
	term_close
}

# --- Export -----------------------------------------------------------------------
range_of() { # 24h|7d|30d|DATE -> FROM TO ; 1 = no range
	TO=$NOW
	if [[ $1 =~ ^([0-9]{1,4})(h|d)$ ]]; then
		FROM=$((10#${BASH_REMATCH[1]} * 3600))
		[[ ${BASH_REMATCH[2]} == d ]] && FROM=$((FROM * 24))
		FROM=$((NOW - FROM))
	elif dt_from_iso "$1"; then
		FROM=$((CIV * 86400 - TZO))
		TO=$((FROM + 86399))
	else return 1; fi
}

series_names() { files_since $((NOW - 30 * 86400)) && LC_ALL=C awk -F '\t' '$1 ~ /^[0-9]+$/ && NF > 2 && !s[$2]++ { print $2 }' "${FILES[@]}" | LC_ALL=C sort; }

csv_out() { # series ("all", or a name; cpu* works) range
	local names=$1
	range_of "$2" || {
		printf 'metrics: %s is no range (24h, 7d, 30d or 2026-12-29)\n' "$2" >&2
		return 2
	}
	files_since "$FROM" || {
		echo "metrics: nothing was recorded then" >&2
		return 1
	}
	# Passed in the environment: -v would read backslashes in a name.
	MET_WANT=$names LC_ALL=C awk -v from="$FROM" -v to="$TO" -v tzo="$TZO" "$NAMES_AWK"'
		BEGIN {
			FS = "\t"; w = ENVIRON["MET_WANT"]; print "time,series,average,lowest,highest"
			if (w ~ /\*$/) { pre = substr(w, 1, length(w) - 1); p = 1 }
		}
		$1 !~ /^[0-9]+$/ || NF < 3 || $1 < from || $1 > to { next }
		w == "all" || $2 == w || (p && substr($2, 1, length(pre)) == pre) {
			y = at($1); s = $2; if (s ~ /[",]/) { gsub(/"/, "\"\"", s); s = "\"" s "\"" }
			printf "%s-%s,%s,%s,%s,%s\n", yr, substr(y, 5), s, $3, (NF > 4 ? $4 : $3), (NF > 4 ? $5 : $3); n++
		}
		END { exit !n }' "${FILES[@]}" || {
		printf 'metrics: no series called %s then; --csv alone lists them\n' "$names" >&2
		return 1
	}
}

f_csv() {
	[[ $file == "~/"* ]] && file=$HOME/${file:2}
	if [[ -z $file || -d $file ]]; then form_bad file "a file name" && return 1; fi
	if [[ $file == */* && ! -d ${file%/*} ]]; then form_bad file "no folder ${file%/*}" && return 1; fi
	return 0
}
do_csv() { # x
	local what=all range=24h file one=""
	action_busy && return
	sel_gi && [[ ${Y_KIND[$GI]} == series ]] && one=${Y_ARG[$GI]}
	term_open "Export as CSV"
	tz_load
	file="$HOME/metrics.csv"
	form_new
	form_add what "what" pick "${one:-all}" "" "all${one:+|$one}|cpu*|mem*|vol*|disk*|net*|tcp*"
	form_add range "of the last" pick "24h" "" "24h|7d|30d"
	form_add file "into" text "$file" "a file; an existing one is replaced after a question"
	form_run Export f_csv || {
		term_close "nothing exported"
		return
	}
	if [[ -e $file ]] && ! confirm_yes "  Replace $file? [y/N] "; then
		term_close "nothing exported"
		return
	fi
	gate "write $file" || {
		term_close "nothing exported"
		return
	}
	if csv_out "$what" "$range" >"$file.part" && mv -f -- "$file.part" "$file"; then
		term_close "written to $file" "$GR"
	else
		rm -f -- "$file.part"
		term_close "nothing exported" "$RE"
	fi
}

show_prom() { # the last sample against the one before is gone: measured now
	local d rc
	d=$(mktemp -d "${TMPDIR:-/tmp}/metrics.XXXXXX") || return 1
	raw >"$d/a"
	sleep 1
	raw >"$d/b"
	delta "$d/a" "$d/b" >"$d/s"
	prom_write "$d/s"
	rc=$?
	rm -rf -- "$d"
	return "$rc"
}

show_series() { # sheet : every value of the selected row's series
	local r=24h
	((SHEET == 2)) && r=7d
	((SHEET == 3)) && r=30d
	csv_out "$1" "$r" | tr ',' '\t'
}

activate() { # Enter / o / second click
	action_busy && return
	sel_gi || return
	case ${Y_KIND[$GI]} in
	series)
		tz_load
		term_open "${Y_KEY[$GI]}"
		page show_series "${Y_ARG[$GI]}"
		term_close
		;;
	minute) do_when "${Y_ARG[$GI]}" ;;
	rec) do_record ;;
	csv) do_csv ;;
	prom)
		term_open "Prometheus text format"
		page show_prom
		term_close
		;;
	*) toast "nothing to open here" ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) && case "$EV" in
	KEY:t) if ((SHEET == 6)); then do_record; else not_here t "it switches the recorder (RECORDER)"; fi ;;
	KEY:e) if ((SHEET == 6)); then do_record on; else not_here e "it sets how often the recorder runs (RECORDER)"; fi ;;
	KEY:T) do_when ;;
	KEY:x) do_csv ;;
	KEY:r) action_busy || start_scan "measured again" ;;
	esac
	return 0
}

# --- Without a terminal -----------------------------------------------------------
need_libs() { # flag
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_DT_LIB_LOADED:-} && -n ${_SC_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} ]] && return 0
	printf 'metrics: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}

scan_now() {
	scan_apply <<EOT
$(scan_job)
EOT
}

cli_verb() { # one of tool.conf's verbs= (act_cli, lib/tui.sh)
	scan_now
	build_list
	case $1 in
	record-on) do_record on "${2:-}" ;;
	record-off) do_record off ;;
	esac
}

tool_check() { # --check [NAME]… : lib/check.sh holds the contract
	local w
	need_libs --check || return 3
	ck_begin metrics "$@" || return "$CK_RC"
	sus_min
	w="over the last $SUS minutes"
	scan_now
	if [[ $F_rec != on ]]; then
		ck_add na record "the recorder is off (./cli.sh metrics record-on)"
	elif [[ -z $F_age ]]; then
		ck_add warn record "it is on, but has written nothing yet"
	else
		ago "$F_age"
		if [[ -n $F_every ]] && ((F_age > F_every * 180 + 60)); then ck_add warn record "the last sample is $AGO old, it should be every $F_every min"; else ck_add ok record "last sample $AGO ago"; fi
	fi
	rw_check
	if [[ $F_nsus =~ ^[0-9]+$ ]] && ((F_nsus >= 3)); then
		if ((F_cpu >= MET_CPU_WARN)); then ck_add warn cpu "$F_cpu% busy $w"; else ck_add ok cpu "$F_cpu% busy $w"; fi
		if ((F_mem >= MET_MEM_WARN)); then ck_add warn memory "$F_mem% used $w"; else ck_add ok memory "$F_mem% used $w"; fi
		if ((F_steal >= MET_STEAL_WARN)); then ck_add warn steal "the host takes $F_steal% of the processor away $w"; else ck_add ok steal "$F_steal% $w"; fi
	else
		for w in cpu memory steal; do ck_add na "$w" "needs three samples within $SUS minutes"; done
	fi
	[[ " ${RC_NM[*]-} " == *" disk "* ]] || ck_add na disk "the forecast needs a day of samples"
	ck_end
}

print_json() { # --list --json
	need_libs --json || return 1
	scan_now
	js_open metrics
	js_val recording "${F_rec:-off}" every_minutes# "$F_every" last_sample_age# "$F_age" samples_24h# "$F_samples"
	rw_json
	js_close
}

print_plain() {
	need_libs --list || return 1
	printf '\n  %s %s\n' "METRICS" "$TOOLBOX_VERSION"
	scan_now
	rw_plain
	printf '\n  %s\n\n' "Run ./cli.sh metrics in a terminal for the interactive UI."
}

usage() { # header lines 5-22 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 22)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	[[ -n ${_TUI_LIB_LOADED:-} ]] && cli_help
	return 0
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} || -z ${_DT_LIB_LOADED:-} || -z ${_SC_LIB_LOADED:-} || -z ${_ROWS_LIB_LOADED:-} ]]; then
		printf 'metrics: missing shared libraries in %s\n' "$SCRIPT_DIR/../../lib" >&2
		printf 'metrics: the TUI needs the toolbox root (lib/ two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="METRICS"
	TUI_DWG="MET-037"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os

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
	--sample)
		[[ ${2:-} != --prom || -n ${3:-} ]] || {
			echo "metrics: --prom needs a file here" >&2
			exit 2
		}
		if [[ ${2:-} == --prom ]]; then do_sample "$3"; else do_sample; fi
		exit $?
		;;
	--prom)
		need_libs --prom || exit 1
		if [[ -z ${2:-} ]]; then
			show_prom
		else
			TD=$(mktemp "${TMPDIR:-/tmp}/metrics.XXXXXX") || exit 1
			show_prom >"$TD" && cp -- "$TD" "$2.$$" && chmod 644 "$2.$$" && mv -f -- "$2.$$" "$2"
			rc=$?
			rm -f -- "$TD" "$2.$$"
			((rc == 0)) || echo "metrics: could not write $2" >&2
			exit "$rc"
		fi
		exit $?
		;;
	--top | --csv)
		need_libs "$1" || exit 1
		tz_load
		if [[ $1 == --top ]]; then
			when_of "${*:2}" || {
				echo 'metrics: --top 03:12, "yesterday 03:12", "2026-12-29 03:12" or -2h' >&2
				exit 2
			}
			[[ -r $STATE_DIR/recorder ]] && read -r F_every _ <"$STATE_DIR/recorder"
			show_top "$WHEN"
		elif [[ -z ${2:-} ]]; then
			series_names
		else csv_out "$2" "${3:-24h}"; fi
		exit $?
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		if [[ -n ${_TUI_LIB_LOADED:-} ]]; then
			act_cli metrics "$@"
			exit $?
		fi
		printf 'metrics: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
