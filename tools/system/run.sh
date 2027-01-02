#!/usr/bin/env bash
# ============================================================================
#  SYSTEM  (part of CLI TOOLBOX; shows the toolbox release version)
#  Identity, time, kernel, limits, swap, hardware and power of this machine
#  Keys   ↑↓ / j k  move     ←→ / Tab / 1-7  sheet     Enter / o  open
#         e edit (hostname, zone, kernel value)   i new (value, limit, swap file)
#         d remove what this tool wrote   t NTP or a swap device on / off
#         T test (time, order of the sysctl files)   v raw output
#         R restart / shut down   c remove old kernels   U restore a backup
#         r rescan   / find   ? help   s settings
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Mouse  click tab/row · click again = Enter · wheel = scroll
#  Flags  -l / --list [--json]  every sheet as text
#         --check [NAME]…   ntp, offset, reboot, swap, temperature, files; exit 0-3
#         -h / --help  this
#  Env    SYS_NTP_MS=500  SYS_REBOOT_DAYS=7  SYS_SWAP_WARN=60 SYS_SWAP_CRIT=90 (%)
#         SYS_FILES_WARN=80 (%)  SYS_ROLLBACK=60 (seconds to keep a net.* value)
#  Needs  sudo for changes; most of them are Linux only
#  Config backups/, state/ next to this script
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "System needs bash."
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
ROOT_DIR="${SCRIPT_DIR%/*/*}"
STATE_DIR=${SYS_STATE:-"${SCRIPT_DIR}/state"}
FX=${SYS_FIXTURES:-}
SR=${FX:+$FX/root} # in front of /proc, /sys and /etc: saved copies of them
TMO=${SYS_TMO:-15}
[[ $TMO =~ ^[1-9][0-9]{0,3}$ ]] || TMO=15
SYSCTL_FILE=/etc/sysctl.d/90-toolbox.conf
LIMITS_FILE=/etc/security/limits.d/90-toolbox.conf
SWAP_MARK="# cli-toolbox swap file"

TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
for _l in util check pkgs net undo files rows; do
	# shellcheck disable=SC1090
	[[ -r ${TUI_LIB%/*}/$_l.sh ]] && . "${TUI_LIB%/*}/$_l.sh"
done
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$ROOT_DIR"

NUM() { [[ ${!1:-} =~ ^[0-9]{1,6}$ ]] || printf -v "$1" '%s' "$2"; }
NUM SYS_NTP_MS 500
NUM SYS_REBOOT_DAYS 7
NUM SYS_SWAP_WARN 60
NUM SYS_SWAP_CRIT 90
NUM SYS_FILES_WARN 80
NUM SYS_ROLLBACK 60
((SYS_ROLLBACK >= 10 && SYS_ROLLBACK <= 900)) || SYS_ROLLBACK=60
# shellcheck disable=SC2034
WF_DIR=${SYS_BACKUPS:-"${SCRIPT_DIR}/backups"} # lib/files.sh
# shellcheck disable=SC2034
UN_DIR=$STATE_DIR UN_SECS=$SYS_ROLLBACK UN_WHAT="kernel settings" UN_KEEP="" # lib/undo.sh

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
TUI_NAME="System"
SUBTITLE="this machine's settings and state"
SHEET_FULL=(IDENTITY TIME KERNEL LIMITS SWAP HARDWARE POWER)
SHEET_ABBR=(ID CLK KRN LIM SWP HW PWR)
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

# The rows and facts: lib/rows.sh.
FACTS="ntp offset reboot reboot_why reboot_at swap swap_used avail files temp temp_crit host zone ntpd"
for _l in $FACTS; do printf -v "F_$_l" '%s' ""; done
NOW0=0 # epoch when SECONDS was 0
if [[ -n ${EPOCHSECONDS:-} ]]; then NOW0=$((EPOCHSECONDS - SECONDS)); else NOW0=$(($(date +%s) - SECONDS)); fi
OSK=linux
case $OSTYPE in darwin*) OSK=macos ;; msys* | cygwin*) OSK=windows ;; linux*) ;; *) OSK=other ;; esac
[[ -n $FX && -r $FX/os ]] && read -r OSK <"$FX/os"

# Kernel values worth knowing on a server: key|test|value|why. "ge" and "eq" name
# a common server setting; "is" only shows the value.
PRESET='vm.swappiness|is||how early memory is moved to swap (0-200, default 60); databases like 1-10
vm.overcommit_memory|is||0 = guess, 1 = always allow (Redis asks for it), 2 = strict
vm.max_map_count|ge|262144|memory maps per process; Elasticsearch and OpenSearch refuse to start below 262144
vm.dirty_ratio|is||percent of memory that may wait to be written before writers are stopped
fs.file-max|is||open files of the whole system
fs.inotify.max_user_watches|ge|524288|watched files per user; editors, file sync and dev servers run out of them
fs.inotify.max_user_instances|ge|512|watchers per user; many containers run out of them
net.core.somaxconn|ge|4096|connections that may wait for a server to accept them
net.ipv4.tcp_max_syn_backlog|ge|4096|half-open connections that may wait
net.ipv4.tcp_syncookies|eq|1|keeps answering during a SYN flood
net.ipv4.ip_forward|is||1 = this machine routes packets (Docker, a VPN and a router need it)
net.ipv4.conf.all.rp_filter|is||drops packets that came in on the wrong interface: 1 strict, 2 loose
net.ipv4.conf.all.accept_redirects|eq|0|a stranger should not change the routes of a server
net.ipv4.tcp_congestion_control|is||bbr is often faster over long distances, cubic is the default
net.ipv4.ip_local_port_range|is||ports for outgoing connections; a busy proxy needs many
net.ipv4.tcp_keepalive_time|is||seconds before an idle connection is probed
kernel.panic|is||seconds until a restart after a kernel crash; 0 = it hangs until somebody comes
kernel.pid_max|is||process numbers available
kernel.randomize_va_space|eq|2|address randomisation makes attacks harder
kernel.kptr_restrict|ge|1|hides kernel addresses from normal users
kernel.dmesg_restrict|eq|1|keeps the kernel log from normal users'

# --- Scan ---------------------------------------------------------------------
cap() { # name cmd…
	local n=$1
	shift
	[[ -n $FX ]] || ut_cap "$TD" "$n" "$TMO" "$@"
}
rc_of() { ut_rc "$TD" "$1"; } # name -> RCN

ms_of() { # "-1.234ms", "+12us", "0.0012 s", "+2h 3min 4s" -> MS (whole, no sign; "" = not a time)
	local t=${1#[-+]} n f u v=0 any=""
	MS=""
	while [[ $t =~ ^[[:space:]]*([0-9]{1,9})(\.([0-9]+))?[[:space:]]*(ns|us|ms|seconds|sec|min|s|h|d|w)?($|[[:space:]]) ]]; do
		t=${t#"${BASH_REMATCH[0]}"}
		n=$((10#${BASH_REMATCH[1]})) f=${BASH_REMATCH[3]}000 u=${BASH_REMATCH[4]} any=1
		case $u in ns | us) ;; ms) v=$((v + n)) ;; min) v=$((v + n * 60000)) ;; h) v=$((v + n * 3600000)) ;; d) v=$((v + n * 86400000)) ;; w) v=$((v + n * 604800000)) ;; *) v=$((v + n * 1000 + 10#${f:0:3})) ;; esac
	done
	[[ -n $any ]] && MS=$v
	return 0
}

s_path() { # sysctl key -> SP, its file below /proc/sys ; 1 = no such name
	[[ $1 =~ ^[a-z][A-Za-z0-9_./-]*$ && $1 != *..* ]] || return 1
	SP=${1//./$'\001'}
	SP=${SP//\//.}
	SP=/proc/sys/${SP//$'\001'//}
}

lin_time() {
	local l k v zone="" ntp="" sync="" svc="" src="" off="" servers="" rtc=""
	rc_of tdshow
	((RCN == 0)) && while IFS='=' read -r k v; do
		case $k in
		Timezone) zone=$v ;;
		NTP) ntp=$v ;;
		NTPSynchronized) sync=$v ;;
		LocalRTC) rtc=$v ;;
		esac
	done <"$TD/tdshow"
	if [[ -z $zone ]]; then
		rw_rd "$SR/etc/timezone"
		zone=$V
		[[ -z $zone && -L $SR/etc/localtime ]] && zone=$(readlink "$SR/etc/localtime") && zone=${zone##*zoneinfo/}
		[[ -z $zone && ! -e $SR/etc/localtime ]] && zone=UTC
	fi
	rc_of tsync
	((RCN == 0)) && while IFS= read -r l; do
		case $l in
		*"Server: "*) src=${l#*Server: } svc=systemd-timesyncd ;;
		*"Offset: "*) off=${l#*Offset: } ;;
		esac
	done <"$TD/tsync"
	rc_of chrony
	if ((RCN == 0)); then
		svc=chrony src=""
		while IFS= read -r l; do
			v=${l#*: }
			case $l in
			"Reference ID"*) src=${v#*\(} && src=${src%\)*} ;;
			"System time"*) off=$v ;;
			"Leap status"*) if [[ $v == Normal* ]]; then sync=yes; else sync=no; fi ;;
			esac
		done <"$TD/chrony"
		[[ -r $TD/chronysrc ]] && while read -r k v _; do [[ $k == [\^=][-*+?x~] ]] && servers+="${servers:+, }$v"; done <"$TD/chronysrc"
	fi
	rc_of ntpq
	if ((RCN == 0)) && [[ -s $TD/ntpq ]]; then
		svc=${svc:-ntpd}
		while IFS= read -r l; do
			[[ $l == *=====* || $l == *remote*refid* || -z $l ]] && continue
			read -r -a a_ <<<"${l:1}"
			servers+="${servers:+, }${a_[0]}"
			if [[ $l == \** ]]; then sync=yes src=${a_[0]} off="${a_[8]:-}ms"; fi
		done <"$TD/ntpq"
	fi
	rw_fact zone "$zone"
	V=$(date '+%Y-%m-%d %H:%M:%S %Z')
	rw_row 1 none "Local time" "" "$V" d
	rw_row 1 zone "Time zone" "$zone" "${zone:-unknown}" d "" "e changes it; running programs keep the old one until they restart"
	case $sync in
	yes)
		rw_row 1 ntp "In sync" "" yes g "" "the clock is kept in step"
		rw_fact ntp yes
		;;
	no)
		rw_row 1 ntp "In sync" "" no r "" "the clock is on its own: certificates, logins and logs go wrong when it drifts"
		rw_fact ntp no
		;;
	*) rw_row 1 ntp "In sync" "" unknown d "" "neither timedatectl, chronyc nor ntpq answered; a container shares its host's clock" ;;
	esac
	case $ntp:$svc in
	yes:*) v="${svc:-on}" ;; no:chrony | no:ntpd | :?*) v=$svc ;; no:*) v=off ;; *) v=unknown ;;
	esac
	rw_fact ntpd "$ntp"
	rw_row 1 ntp "NTP service" "$ntp" "$v" "$([[ $v == off ]] && echo y || echo d)" "" "t switches it on or off"
	[[ -n $src ]] && rw_row 1 none "Time source" "" "$src" d "" "${servers:+servers: $servers}"
	if [[ -n $off ]]; then
		ms_of "$off"
		rw_fact offset "$MS"
		rw_row 1 none Offset "" "$off" "$([[ -z $MS ]] && echo d || { ((MS > SYS_NTP_MS)) && echo y || echo g; })" "" "how far this clock is from the server; --check warns from $SYS_NTP_MS ms (SYS_NTP_MS)"
	fi
	[[ -n $rtc ]] && rw_row 1 none "Hardware clock" "" "$([[ $rtc == yes ]] && echo "local time" || echo UTC)" "$([[ $rtc == yes ]] && echo y || echo d)" "" "it should keep UTC, local time jumps twice a year"
}

lin_kernel() {
	local l k t want why v w c n=0 file=$SR$SYSCTL_FILE mine=" " cur
	local -a mk=() mv_=()
	if [[ -r $file ]]; then
		while IFS= read -r l || [[ -n $l ]]; do
			[[ $l == [\#\;]* || $l != *=* ]] && continue
			k=${l%%=*} v=${l#*=}
			k=${k//[[:space:]]/} v=${v#"${v%%[![:space:]]*}"}
			s_path "$k" || continue
			mk+=("$k") mv_+=("$v")
			mine+="$k "
		done <"$file"
	fi
	if ((${#mk[@]})); then
		rw_grp 2 "SET BY THE TOOLBOX"
		for ((n = 0; n < ${#mk[@]}; n++)); do
			s_path "${mk[$n]}"
			rw_rd "$SR$SP"
			cur=${V//$'\t'/ }
			if [[ $cur == "${mv_[$n]}" ]]; then
				rw_row 2 mysysctl "${mk[$n]}" "$cur" "$cur" g "${mv_[$n]}" "in $SYSCTL_FILE; d takes it out"
			else rw_row 2 mysysctl "${mk[$n]}" "$cur" "${cur:-gone}" y "${mv_[$n]}" "$SYSCTL_FILE says ${mv_[$n]}: a later file or a program set something else (T shows the order)"; fi
		done
	fi
	rw_grp 2 "KERNEL VALUES"
	while IFS='|' read -r k t want why; do
		[[ $mine == *" $k "* ]] && continue
		s_path "$k"
		[[ -r $SR$SP ]] || continue
		rw_rd "$SR$SP"
		v=${V//$'\t'/ } c=d w=""
		case $t in
		ge) if [[ $v =~ ^[0-9]{1,18}$ ]] && ((v < want)); then c=y w="servers usually have at least $want · "; else c=g; fi ;;
		eq) if [[ $v == "$want" ]]; then c=g; else c=y w="servers usually have $want · "; fi ;;
		esac
		rw_row 2 sysctl "$k" "$v" "$v" "$c" "$want" "$w$why"
	done <<<"$PRESET"
	lin_kernels
	if [[ -r $SR/proc/modules ]]; then
		n=0
		while read -r _; do n=$((n + 1)); done <"$SR/proc/modules"
		rw_grp 2 MODULES
		rw_row 2 modules "Loaded modules" "" "$n" d "" "Enter lists them"
	fi
}

lin_kernels() { # installed kernels ; "old" = surely older than the running one, same flavour
	local run=$KREL v n=0 at=-1 st
	local -a vs=()
	rc_of kernels
	((RCN == 0)) && [[ -r $TD/kernels ]] || return 0
	# Oldest first: rpm by install time (its versions do not sort as text), dpkg by
	# version within the flavour of the running kernel (amd64, rpi-2712), no -dbg.
	vs=($(LC_ALL=C awk -F'|' -v run="$run" '
		function fl(s) { sub(/^[0-9][0-9.]*(-[0-9]+)?/, "", s); return s }
		$1 ~ /^linux-image-(unsigned-)?[0-9]/ && $2 ~ /^ii/ && $1 !~ /-dbg$/ { sub(/^linux-image-(unsigned-)?/, "", $1); print (fl($1) == fl(run)) "|" $1 "|" $1 }
		$1 ~ /^kernel(-core|-default)?$/ && $3 ~ /^[0-9]+$/ { printf "1|%020d|%s\n", $3, $2 }' "$TD/kernels" | LC_ALL=C sort -u | sort -t'|' -k1,1 -k2,2V 2>/dev/null))
	((${#vs[@]})) || return 0
	rw_grp 2 "INSTALLED KERNELS"
	for ((n = 0; n < ${#vs[@]}; n++)); do [[ ${vs[$n]##*|} == "$run" ]] && at=$n; done
	st=" "
	for ((n = 0; n < ${#vs[@]}; n++)); do
		v=${vs[$n]##*|}
		[[ $st == *" $v "* ]] && continue
		st+="$v "
		if ((n == at)) || [[ $v == "$run" ]]; then
			rw_row 2 kernel "$v" "" running g
		elif [[ ${vs[$n]} == 0* ]]; then
			rw_row 2 kernel "$v" "" "other flavour" d "" "not of the kind that runs: left alone"
		elif ((n < at)); then
			rw_row 2 oldkernel "$v" "$v" old d "" "older than the running one: c removes the old ones"
		else
			rw_row 2 kernel "$v" "" newer "$( ((at >= 0)) && echo y || echo d)" "" "starts with the next restart, when it is the newest"
		fi
	done
}

lin_limits() {
	local a b c f l used max p
	rw_grp 3 "THIS SHELL"
	for l in "open files|n" "processes|u" "locked memory (KB)|l" "stack (KB)|s" "core files (blocks)|c"; do
		a=$(ulimit -S"${l#*|}" 2>/dev/null) b=$(ulimit -H"${l#*|}" 2>/dev/null)
		[[ -n $a ]] && rw_row 3 ulimit "${l%|*}" "${l#*|}" "$a" d "$b" "soft limit; hard limit $b. i sets one for a user at the next login"
	done
	rw_rd "$SR/proc/sys/fs/file-nr"
	read -r used _ max <<<"$V"
	if [[ $used =~ ^[0-9]+$ && $max =~ ^[1-9][0-9]*$ ]]; then
		if ((${#max} > 15)); then p=0; else p=$((used * 100 / max)); fi
		rw_fact files "$p"
		((${#max} > 15)) && max="no real limit"
		rw_grp 3 "WHOLE SYSTEM"
		rw_row 3 none "Open files" "$p" "$used" "$( ((p >= SYS_FILES_WARN)) && echo r || echo g)" "" "$p% of $max (fs.file-max)"
	fi
	if [[ -s $TD/sdlim ]]; then
		rw_grp 3 "SERVICES (SYSTEMD DEFAULTS)"
		while IFS='=' read -r a b; do
			[[ -n $b ]] && rw_row 3 none "${a#Default}" "" "$b" d "" "for every service without its own value; set one with LimitNOFILE= and the like in the unit (the services tool edits units)"
		done <"$TD/sdlim"
	fi
	c=0
	for f in "$SR/etc/security/limits.conf" "$SR"/etc/security/limits.d/*.conf; do
		[[ -r $f ]] || continue
		while read -r a b l p _; do
			[[ -z $p || $a == \#* ]] && continue
			((c)) || rw_grp 3 "LOGIN LIMITS (LIMITS.D)"
			c=1
			if [[ ${f#"$SR"} == "$LIMITS_FILE" ]]; then
				rw_row 3 mylimit "$a $l" "$a $b $l $p" "$p" g "$b" "in $LIMITS_FILE; d takes it out"
			else rw_row 3 none "$a $l" "" "$p" d "$b" "${f#"$SR"}"; fi
		done <"$f"
	done
}

swap_dev() { # fstab name -> the name /proc/swaps has: links followed (LVM, UUID=…)
	local d=$1 v=${1#*=}
	v=${v//\"/}
	case $1 in
	UUID=*) d=/dev/disk/by-uuid/$v ;;
	LABEL=*) d=/dev/disk/by-label/$v ;;
	PARTUUID=*) d=/dev/disk/by-partuuid/$v ;;
	PARTLABEL=*) d=/dev/disk/by-partlabel/$v ;;
	esac
	v=$(readlink -f "$d" 2>/dev/null)
	printf '%s' "${v:-$1}"
}

lin_swap() {
	local a b c d e l tot=0 used=0 seen=" " mark="" k p dev
	local mt=0 av=0 st=0 sf=0
	while read -r k a _; do
		case $k in MemTotal:) mt=$a ;; MemAvailable:) av=$a ;; SwapTotal:) st=$a ;; SwapFree:) sf=$a ;; esac
	done <"$SR/proc/meminfo"
	used=$((st - sf))
	kb_human "$mt"
	a=$KBH
	kb_human "$av"
	rw_row 4 none Memory "" "$a" d "" "$KBH of it is available"
	rw_fact avail "$av"
	if ((st)); then
		p=$((used * 100 / st))
		kb_human "$used"
		a=$KBH
		kb_human "$st"
		rw_row 4 none "Swap in use" "$p" "$p%" "$( ((p >= SYS_SWAP_CRIT)) && echo r || { ((p >= SYS_SWAP_WARN)) && echo y || echo g; })" "" "$a of $KBH"
		rw_fact swap "$p"
	else rw_row 4 none "Swap in use" "" none d "" "no swap is on: the kernel stops a program when memory runs out (i makes a swap file)"; fi
	rw_fact swap_used "$used"
	rw_rd "$SR/proc/sys/vm/swappiness"
	[[ -n $V ]] && rw_row 4 sysctl vm.swappiness "$V" "$V" d "" "how early memory is moved to swap (0-200, default 60); databases like 1-10"
	rw_grp 4 DEVICES
	while read -r a b c d e; do
		[[ $a == Filename || -z $a ]] && continue
		a=${a//\\040/ }
		seen+="$a "
		kb_human "$c"
		k=$KBH
		kb_human "$d"
		rw_row 4 swapdev "$a" "$a" on g "$d" "$b · $k · $KBH in use · priority $e"
	done <"$SR/proc/swaps"
	[[ -r $SR/etc/fstab ]] && while IFS= read -r l || [[ -n $l ]]; do
		if [[ $l == "$SWAP_MARK"* ]]; then
			mark=1
			continue
		fi
		read -r a b c d _ <<<"$l"
		if [[ $a != \#* && $c == swap ]]; then
			dev=$a
			[[ -z $FX ]] && dev=$(swap_dev "$a")
			[[ $seen == *" ${dev:-$a} "* ]] || rw_row 4 swapdev "$a" "$a" off y 0 "in /etc/fstab, but not in use: t switches it on"
			[[ -n $mark ]] && rw_row 4 myswap "$a" "$a" "swap file" d "" "made by the toolbox, d removes it"
		fi
		mark=""
	done <"$SR/etc/fstab"
}

lin_hw() {
	local l v n=0 d s nm t lab i mx cr worst="" c first
	V=""
	[[ -r $SR/proc/cpuinfo ]] && while IFS= read -r l; do [[ $l == "model name"* ]] && V=${l#*: } && break; done <"$SR/proc/cpuinfo"
	[[ -z $V && -r $SR/proc/device-tree/model ]] && V=$(tr -d '\0' <"$SR/proc/device-tree/model")
	for d in "$SR"/sys/devices/system/cpu/cpu[0-9]*; do [[ -d $d ]] && n=$((n + 1)); done
	rw_row 5 raw Processor "" "${V:-unknown}" d "" "$n logical processors"
	v=""
	for d in sys_vendor product_name; do
		rw_rd "$SR/sys/class/dmi/id/$d"
		[[ -n $V ]] && v+="${v:+ }$V"
	done
	[[ -n $v ]] && rw_row 5 raw Machine "" "$v" d
	rw_rd "$SR/sys/class/dmi/id/bios_version"
	v=$V
	rw_rd "$SR/sys/class/dmi/id/bios_date"
	[[ -n $v ]] && rw_row 5 raw Firmware "" "$v" d "" "${V:+from $V}"
	if [[ -s $TD/dmi ]]; then
		first=1 s="" nm="" t=""
		while IFS= read -r l || [[ -n $l ]]; do
			l=${l#"${l%%[![:space:]]*}"}
			case $l in
			"Size: No"*) s="" ;;
			"Size: "*) s=${l#*: } ;;
			"Locator: "*) nm=${l#*: } ;;
			"Speed: "*) t=${l#*: } ;;
			"Memory Device" | "")
				if [[ -n $s && -n $nm ]]; then
					((first)) && rw_grp 5 "MEMORY MODULES"
					first=0
					rw_row 5 none "$nm" "" "$s" d "" "$t"
				fi
				s="" nm=""
				;;
			esac
		done < <(cat "$TD/dmi" && printf '\n\n')
	fi
	first=1
	for d in "$SR"/sys/block/*; do
		nm=${d##*/}
		case $nm in loop* | ram* | zram* | dm-* | md* | sr* | fd* | nbd* | '*') continue ;; esac
		rw_rd "$d/size"
		[[ $V =~ ^[1-9][0-9]*$ ]] || continue
		kb_human $((V / 2))
		rw_rd "$d/queue/rotational"
		t=SSD
		[[ $V == 1 ]] && t="reports as HDD"
		rw_rd "$d/device/model"
		((first)) && rw_grp 5 DISKS
		first=0
		rw_row 5 none "$nm" "" "$KBH" d "" "${V:+$V · }$t"
	done
	first=1
	for d in "$SR"/sys/class/net/*; do
		nm=${d##*/}
		[[ $nm == lo || $nm == '*' ]] && continue
		[[ -e $d/device || $nm == eth* ]] || continue
		rw_rd "$d/operstate"
		s=$V
		rw_rd "$d/speed"
		t=""
		[[ $V =~ ^[1-9][0-9]*$ ]] && t="$V Mbit/s"
		rw_rd "$d/address"
		((first)) && rw_grp 5 "NETWORK CARDS"
		first=0
		rw_row 5 none "$nm" "" "${s:-unknown}" "$([[ $s == up ]] && echo g || echo d)" "" "$t${t:+ · }$V"
	done
	first=1
	for i in "$SR"/sys/class/hwmon/hwmon*/temp*_input "$SR"/sys/class/hwmon/hwmon*/fan*_input; do
		[[ -r $i ]] || continue
		rw_rd "$i"
		[[ $V =~ ^[0-9]+$ ]] || continue
		s=$V d=${i%/*}
		rw_rd "$d/name"
		nm=$V
		rw_rd "${i%_input}_label"
		lab=${V:-${i##*/}}
		lab=${lab%_input}
		((first)) && rw_grp 5 "SENSORS"
		first=0
		if [[ $i == */fan* ]]; then
			rw_row 5 raw "$nm $lab" "" "$s rpm" d
			continue
		fi
		mx="" cr="" c=g
		rw_rd "${i%_input}_max"
		# Some chips report 0 or an absurd number for "no limit".
		[[ $V =~ ^[1-9][0-9]{4,5}$ ]] && ((V < 150000)) && mx=$V
		rw_rd "${i%_input}_crit"
		[[ $V =~ ^[1-9][0-9]{4,5}$ ]] && ((V < 150000)) && cr=$V
		if [[ -n $cr ]] && ((s >= cr)); then
			c=r
		elif [[ -n $mx ]] && ((s >= mx)); then c=y; fi
		[[ $c == g ]] || worst+="${worst:+, }$nm $lab $((s / 1000)) °C"
		rw_row 5 raw "$nm $lab" "" "$((s / 1000)) °C" "$c" "" "${mx:+high from $((mx / 1000)) °C}${cr:+${mx:+, }critical from $((cr / 1000)) °C}"
		[[ $c == r ]] && rw_fact temp_crit 1
	done
	rw_fact temp "${worst:-$( ((first)) || echo ok)}"
}

lin_power() {
	local l u="" m="" kern=$KREL rc="" at="" s apt=0
	rc_of needs
	[[ $RCN == [01] ]] && rc=$RCN
	[[ -z $FX ]] && [[ -e /.dockerenv || -e /run/.containerenv ]] && kern=""
	[[ -e $SR/etc/debian_version ]] && apt=1
	pk_reboot "$SR/var/run/reboot-required" "$SR/var/run/reboot-required.pkgs" "$rc" "$kern" "$SR/lib/modules" $apt
	if [[ $PK_RB == 1 && -e $SR/var/run/reboot-required ]]; then
		at=$(stat -c %Y "$SR/var/run/reboot-required" 2>/dev/null)
		rw_fact reboot_at "$at"
	fi
	p_restart "$at"
	if [[ -r $SR/run/systemd/shutdown/scheduled ]]; then
		while IFS='=' read -r l s; do
			case $l in USEC) u=${s%??????} ;; MODE) m=$s ;; esac
		done <"$SR/run/systemd/shutdown/scheduled"
		[[ $u =~ ^[0-9]+$ ]] && rw_when "$u"
		rw_row 6 sched "Scheduled $m" "$m" "$V" y "" "Enter cancels it"
	else rw_row 6 none "Scheduled shutdown" "" none d "" "R restarts or shuts down, now or later"; fi
}

p_restart() { # [since] : PK_RB / PK_RBT -> the restart row
	local s=""
	rw_fact reboot "$PK_RB"
	rw_fact reboot_why "${PK_RBF:+$PK_RBT}"
	[[ -n ${1:-} ]] && rw_dur $((NOW0 + SECONDS - $1)) && s=" (for $V)"
	case $PK_RB in
	1) rw_row 6 none "Restart needed" "" yes y "" "$PK_RBT$s" ;;
	0) rw_row 6 none "Restart needed" "" no g "" "$PK_RBT" ;;
	*) rw_row 6 none "Restart needed" "" unknown d "" "$PK_RBT" ;;
	esac
}

lin_id() {
	local l os="" v up
	rw_rd "$SR/etc/hostname"
	v=${V:-$HN}
	[[ -r $SR/etc/os-release ]] && while IFS= read -r l; do [[ $l == PRETTY_NAME=* ]] && os=${l#*=} && os=${os//\"/}; done <"$SR/etc/os-release"
	rw_fact host "$HN"
	rw_row 0 host Hostname "$HN" "$HN" d "" "$([[ $v == "$HN" ]] || printf '/etc/hostname says %s: after a restart it is that · ' "$v")e changes it"
	rw_row 0 raw "Operating system" "" "${os:-Linux}" d
	rw_row 0 none Kernel "" "$KREL" d
	V=""
	rc_of virt
	[[ -s $TD/virt ]] && rw_rd "$TD/virt"
	[[ -n $V ]] && rw_row 0 none Virtualization "" "$V" d "" "$([[ $V == none ]] && echo "this is a physical machine")"
	rw_rd "$SR/etc/machine-id"
	[[ -n $V ]] && rw_row 0 none "Machine id" "" "$V" d "" "must be different on every machine: a cloned disk copies it"
	rw_rd "$SR/proc/uptime"
	up=${V%%.*}
	if [[ $up =~ ^[0-9]+$ ]]; then
		rw_dur "$up"
		l=$V
		rw_when $((NOW0 + SECONDS - up))
		rw_row 0 none Uptime "" "$l" d "" "since $V"
	fi
	boots
}

boots() { # the last starts, from last(1) or the journal
	local l n=0
	if [[ -s $TD/boots ]]; then
		while IFS= read -r l; do
			[[ $l == reboot* ]] && ((n < 5)) || continue
			((n)) || rw_grp 0 "LAST STARTS"
			n=$((n + 1))
			l=${l#reboot} && l=${l#"${l%%[![:space:]]*}"}
			l=${l#system boot} && l=${l#time} && l=${l#"${l%%[![:space:]]*}"}
			rw_row 0 none "Start $n" "" "$l" d
		done <"$TD/boots"
	elif [[ -s $TD/jboots ]]; then
		while IFS= read -r l; do
			[[ $l =~ ^\ *(-?[0-9]+)\ +[0-9a-f]{32}\ +(.*)$ ]] || continue
			((n)) || rw_grp 0 "LAST STARTS"
			n=$((n + 1))
			rw_row 0 none "Start ${BASH_REMATCH[1]}" "" "${BASH_REMATCH[2]%%—*}" d "" "${BASH_REMATCH[2]}"
		done < <(tail -n 5 "$TD/jboots")
	fi
}

collect_linux() {
	local -a su=()
	KREL="" HN=${HOSTNAME:-}
	rw_rd "$SR/proc/sys/kernel/osrelease"
	KREL=$V
	rw_rd "$SR/proc/sys/kernel/hostname"
	HN=${V:-$HN}
	((${EUID:-1})) && sudo -n true 2>/dev/null && su=(sudo -n)
	command -v timedatectl >/dev/null 2>&1 && {
		cap tdshow timedatectl show
		cap tsync timedatectl timesync-status
	}
	command -v chronyc >/dev/null 2>&1 && {
		cap chrony chronyc -n tracking
		cap chronysrc chronyc -n sources
	}
	command -v ntpq >/dev/null 2>&1 && cap ntpq ntpq -pn
	command -v systemctl >/dev/null 2>&1 && cap sdlim systemctl show -p DefaultLimitNOFILE -p DefaultLimitNPROC -p DefaultTasksMax -p DefaultTimeoutStopUSec
	command -v systemd-detect-virt >/dev/null 2>&1 && cap virt systemd-detect-virt
	command -v last >/dev/null 2>&1 && cap boots last reboot
	command -v journalctl >/dev/null 2>&1 && cap jboots journalctl --list-boots --no-pager -q
	command -v needs-restarting >/dev/null 2>&1 && cap needs needs-restarting -r
	command -v dmidecode >/dev/null 2>&1 && ((${EUID:-1} == 0 || ${#su[@]})) && cap dmi ${su[@]+"${su[@]}"} dmidecode -t 17
	if command -v dpkg-query >/dev/null 2>&1; then
		# shellcheck disable=SC2016
		cap kernels dpkg-query -W -f '${Package}|${db:Status-Abbrev}\n' 'linux-image-*' 'linux-headers-*' 'linux-modules-*'
	elif command -v rpm >/dev/null 2>&1; then
		cap kernels rpm -qa --qf '%{NAME}|%{VERSION}-%{RELEASE}.%{ARCH}|%{INSTALLTIME}\n' 'kernel*'
	fi
	wait
	lin_id
	lin_time
	lin_kernel
	lin_limits
	lin_swap
	lin_hw
	lin_power
}

collect_macos() {
	local l k v n=0
	command -v sw_vers >/dev/null 2>&1 && cap swvers sw_vers
	cap sysctl sysctl hw.model hw.memsize hw.ncpu machdep.cpu.brand_string kern.osrelease kern.boottime kern.maxfiles kern.maxproc kern.num_files kern.ipc.somaxconn vm.swapusage
	cap cname scutil --get ComputerName
	cap boots last reboot
	cap pmset pmset -g sched
	cap launchlim launchctl limit
	cap ntpon sudo -n systemsetup -getusingnetworktime
	wait
	HN=${HOSTNAME:-}
	rw_fact host "${HN%%.*}"
	rw_row 0 host Hostname "$HN" "$HN" d "" "e changes it"
	rw_rd "$TD/cname"
	[[ -n $V ]] && rw_row 0 none "Computer name" "" "$V" d
	v=""
	[[ -r $TD/swvers ]] && while IFS=: read -r k l; do [[ $k == Product* ]] && l=${l#"${l%%[![:space:]]*}"} && v+="${v:+ }$l"; done <"$TD/swvers"
	rw_row 0 raw "Operating system" "" "${v:-macOS}" d
	V=$(date '+%Y-%m-%d %H:%M:%S %Z')
	rw_row 1 none "Local time" "" "$V" d
	v=$(readlink /etc/localtime 2>/dev/null)
	rw_fact zone "${v##*zoneinfo/}"
	rw_row 1 zone "Time zone" "${v##*zoneinfo/}" "${v##*zoneinfo/}" d "" "e changes it"
	rw_rd "$TD/ntpon"
	case $V in
	*": On"*)
		rw_row 1 ntp "NTP service" yes on g "" "t switches it"
		rw_fact ntpd yes
		;;
	*": Off"*)
		rw_row 1 ntp "NTP service" no off y "" "t switches it"
		rw_fact ntpd no
		;;
	*) rw_row 1 ntp "NTP service" "" unknown d "" "macOS tells only root; T asks a time server how far the clock is off" ;;
	esac
	rw_grp 2 "KERNEL VALUES"
	[[ -r $TD/sysctl ]] && while IFS= read -r l; do
		k=${l%%:*} v=${l#*: }
		case $k in
		hw.model) rw_row 5 raw Machine "" "$v" d ;;
		machdep.cpu.brand_string) rw_row 5 raw Processor "" "$v" d ;;
		hw.ncpu) rw_row 5 raw "Logical processors" "" "$v" d ;;
		hw.memsize) [[ $v =~ ^[0-9]+$ ]] && kb_human $((v / 1024)) && rw_row 4 none Memory "" "$KBH" d ;;
		kern.osrelease) rw_row 0 none Kernel "" "Darwin $v" d ;;
		kern.boottime)
			[[ $v =~ sec\ =\ ([0-9]+) ]] || continue
			n=${BASH_REMATCH[1]}
			rw_dur $((NOW0 + SECONDS - n))
			l=$V
			rw_when "$n"
			rw_row 0 none Uptime "" "$l" d "" "since $V"
			;;
		vm.swapusage)
			[[ $v =~ total\ =\ ([0-9]+).*used\ =\ ([0-9]+) ]] || continue
			n=0
			((BASH_REMATCH[1])) && n=$((BASH_REMATCH[2] * 100 / BASH_REMATCH[1]))
			rw_row 4 none "Swap in use" "$n" "$n%" "$( ((n >= SYS_SWAP_WARN)) && echo y || echo g)" "" "$v (macOS sizes it by itself)"
			rw_fact swap "$n"
			;;
		kern.*) rw_row 2 none "$k" "" "$v" d ;;
		esac
	done <"$TD/sysctl"
	[[ -r $TD/launchlim ]] && while read -r k l v; do [[ -n $v ]] && rw_row 3 none "$k" "" "$l" d "$v" "soft limit; hard limit $v (launchd)"; done <"$TD/launchlim"
	boots
	n=0
	[[ -r $TD/pmset ]] && while IFS= read -r l; do
		[[ $l == *shutdown* || $l == *restart* || $l == *wake* || $l == *poweron* ]] || continue
		n=$((n + 1))
		rw_row 6 none "Scheduled $n" "" "${l#"${l%%[![:space:]]*}"}" d "" "pmset"
	done <"$TD/pmset"
	rw_row 6 none "Restart needed" "" unknown d "" "macOS says so itself: System Settings › Software Update"
	rw_row 6 none "Scheduled shutdown" "" "${n/#0/none}" d "" "R restarts or shuts down"
}

# One PowerShell start for everything, fed on stdin, one statement per line (5.1).
IFS= read -r -d "" SYS_PS <<'PS' || true
$ErrorActionPreference='SilentlyContinue'
$o=Get-CimInstance Win32_OperatingSystem
'os='+$o.Caption+' '+$o.Version
'kernel='+$o.BuildNumber
'up='+[int64]((Get-Date)-$o.LastBootUpTime).TotalSeconds
'mem='+$o.TotalVisibleMemorySize+'|'+$o.FreePhysicalMemory
'swap='+$o.SizeStoredInPagingFiles+'|'+$o.FreeSpaceInPagingFiles
$c=Get-CimInstance Win32_ComputerSystem
'machine='+$c.Manufacturer+' '+$c.Model
'virt='+$c.HypervisorPresent
$b=Get-CimInstance Win32_BIOS
'bios='+$b.SMBIOSBIOSVersion+'|'+$b.ReleaseDate.ToString('yyyy-MM-dd')
Get-CimInstance Win32_Processor|ForEach-Object{'cpu='+$_.Name.Trim()+'|'+$_.NumberOfLogicalProcessors}
Get-CimInstance Win32_PhysicalMemory|ForEach-Object{'dimm='+$_.DeviceLocator+'|'+[int64]($_.Capacity/1024)+'|'+$_.Speed}
Get-PhysicalDisk|ForEach-Object{'disk='+$_.FriendlyName+'|'+[int64]($_.Size/1024)+'|'+$_.MediaType+'|'+$_.HealthStatus}
Get-NetAdapter -Physical|ForEach-Object{'nic='+$_.Name+'|'+$_.Status+'|'+$_.LinkSpeed+'|'+$_.InterfaceDescription}
Get-CimInstance Win32_PageFileUsage|ForEach-Object{'page='+$_.Name+'|'+$_.AllocatedBaseSize+'|'+$_.CurrentUsage}
'reboot_cbs='+(Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')
'reboot_wu='+(Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
'end=1'
Get-WinEvent -FilterHashtable @{LogName='System';ProviderName='Microsoft-Windows-Kernel-General';Id=12} -MaxEvents 5|ForEach-Object{'boot='+$_.TimeCreated.ToString('yyyy-MM-dd HH:mm')}
PS
sys_ps() { printf '%s\n' "$SYS_PS" | nt_nopc powershell.exe -NoProfile -NonInteractive -Command -; }

collect_windows() {
	local l k v a b c d n=0 last="" cbs="" wu="" src="" leap="" off="" end=0 tz=""
	TMO=$((TMO * 3)) cap ps sys_ps # its slowest part, the starts, comes last
	cap w32tm nt_nopc w32tm.exe /query /status /verbose
	cap tz nt_nopc tzutil.exe /g
	wait
	HN=${HOSTNAME:-${COMPUTERNAME:-}}
	rw_fact host "$HN"
	rw_row 0 host Hostname "$HN" "$HN" d "" "e changes it (after a restart)"
	[[ -r $TD/ps ]] && while IFS= read -r l; do
		l=${l%$'\r'}
		k=${l%%=*} v=${l#*=}
		IFS='|' read -r a b c d <<<"$v"
		case $k in dimm | disk | nic | page | boot) [[ $k == "$last" ]] || case $k in
			dimm) rw_grp 5 "MEMORY MODULES" ;; disk) rw_grp 5 DISKS ;; nic) rw_grp 5 "NETWORK CARDS" ;; page) rw_grp 4 "PAGE FILES" ;; boot) rw_grp 0 "LAST STARTS" ;;
			esac ;;
		esac
		last=$k
		case $k in
		os) rw_row 0 raw "Operating system" "" "$v" d ;;
		kernel) rw_row 0 none Build "" "$v" d ;;
		virt) rw_row 0 none Hypervisor "" "$([[ $v == True ]] && echo present || echo none)" d "" "present on a virtual machine, and on a PC with Hyper-V or WSL 2" ;;
		up)
			[[ $v =~ ^[0-9]+$ ]] || continue
			rw_dur "$v"
			a=$V
			rw_when $((NOW0 + SECONDS - v))
			rw_row 0 none Uptime "" "$a" d "" "since $V (fast startup does not reset it, a restart does)"
			;;
		mem)
			[[ $a$b =~ ^[0-9]+$ ]] || continue
			kb_human "$a"
			c=$KBH
			kb_human "$b"
			rw_row 4 none Memory "" "$c" d "" "$KBH of it is free"
			;;
		swap)
			[[ $a$b =~ ^[0-9]+$ ]] && ((a)) || continue
			n=$(((a - b) * 100 / a))
			kb_human "$a"
			rw_row 4 none "Page file in use" "$n" "$n%" "$( ((n >= SYS_SWAP_CRIT)) && echo r || { ((n >= SYS_SWAP_WARN)) && echo y || echo g; })" "" "of $KBH; Windows sizes it by itself"
			rw_fact swap "$n"
			;;
		page) rw_row 4 none "$a" "" "$c MB" d "" "in use, of $b MB" ;;
		machine) rw_row 5 raw Machine "" "$v" d ;;
		bios) rw_row 5 raw Firmware "" "$a" d "" "from $b" ;;
		cpu) rw_row 5 raw Processor "" "$a" d "" "$b logical processors" ;;
		dimm) [[ $b =~ ^[0-9]+$ ]] && kb_human "$b" && rw_row 5 none "$a" "" "$KBH" d "" "$c MT/s" ;;
		disk) [[ $b =~ ^[0-9]+$ ]] && kb_human "$b" && rw_row 5 none "$a" "" "$KBH" "$([[ $d == Healthy ]] && echo g || echo r)" "" "$c · $d" ;;
		nic) rw_row 5 none "$a" "" "$b" "$([[ $b == Up ]] && echo g || echo d)" "" "$c · $d" ;;
		boot) rw_row 0 none "Start" "" "$v" d ;;
		reboot_cbs) cbs=$v ;;
		reboot_wu) wu=$v ;;
		end) end=1 ;;
		esac
	done <"$TD/ps"
	((end)) || rw_row 0 none PowerShell "" "no answer" r "" "powershell.exe is needed for most of these rows"
	V=$(date '+%Y-%m-%d %H:%M:%S')
	rw_row 1 none "Local time" "" "$V" d
	rw_rd "$TD/tz"
	tz=${V%$'\r'}
	rw_fact zone "$tz"
	rw_row 1 zone "Time zone" "$tz" "${tz:-unknown}" d "" "e changes it"
	[[ -r $TD/w32tm ]] && while IFS= read -r l; do
		l=${l%$'\r'}
		case $l in
		"Leap Indicator:"*) leap=${l#*: } ;;
		"Source:"*) src=${l#*: } && src=${src%% *} ;;
		"Phase Offset:"*) off=${l#*: } ;;
		"Last Successful Sync Time:"*) v=${l#*Time: } ;;
		esac
	done <"$TD/w32tm"
	if [[ -z $leap ]]; then
		rw_row 1 ntp "In sync" "" unknown d "" "w32tm gave no status: the Windows Time service is stopped, or this is no English Windows"
	else
		if [[ $leap == *"not synchronized"* || $src == Local || $src == Free-running* ]]; then
			rw_row 1 ntp "In sync" "" no r "" "last sync: $v"
			rw_fact ntp no
		else
			rw_row 1 ntp "In sync" "" yes g "" "last sync: $v"
			rw_fact ntp yes
		fi
		rw_row 1 none "Time source" "" "${src%%,*}" d
		if [[ -n $off ]]; then
			ms_of "$off"
			rw_fact offset "$MS"
			rw_row 1 none Offset "" "$off" "$([[ -z $MS ]] && echo d || { ((MS > SYS_NTP_MS)) && echo y || echo g; })" "" "how far this clock was from the server at the last look"
		fi
	fi
	if [[ -z $cbs$wu ]]; then PK_RB="" PK_RBT="PowerShell gave no answer" PK_RBF=1; else
		PK_RB=0 PK_RBT=""
		[[ $cbs == True ]] && PK_RBT="component servicing"
		[[ $wu == True ]] && PK_RBT+="${PK_RBT:+ and }Windows Update"
		if [[ -n $PK_RBT ]]; then PK_RB=1 PK_RBT="a restart is pending for $PK_RBT"; else PK_RBT="no pending restart (servicing, Windows Update)"; fi
	fi
	p_restart
	rw_row 6 none "Scheduled shutdown" "" "not shown" d "" "Windows does not tell; R can still cancel one"
	rw_row 2 none "Kernel values" "" "Linux only" d "" "Windows has no sysctl"
	rw_row 3 none Limits "" "Linux, macOS" d "" "Windows has no limits per login"
}

scan_job() { # -> scan lines on stdout
	if [[ -n $FX ]]; then TD=$FX; else
		TD=$(mktemp -d "${TMPDIR:-/tmp}/system.XXXXXX") || return 1
		# shellcheck disable=SC2064
		trap "rm -rf -- '$TD'" EXIT
		trap 'exit 130' INT TERM HUP
	fi
	case $OSK in
	linux) collect_linux ;;
	macos) collect_macos ;;
	windows) collect_windows ;;
	*) rw_row 0 none System "" "not supported" r "" "Linux, macOS and Windows only" ;;
	esac
	[[ -n $FX ]] || rm -rf -- "$TD"
	return 0
}

scan_apply() { rw_apply; } # stdin: scan_job output

start_scan() { # [toast when finished]
	SCAN_MSG=${1:-}
	JOB=scan
	BUSY_MSG="reading this machine…"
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
sheet_columns() { COLH=(WHAT VALUE "" NOTE:60); }
row_cols() { ROWC=("${Y_NOTE[$1]}"); } # item index -> ROWC

build_list() { rw_list; }

prim_label() {
	PRIM=raw
	sel_gi || return 0
	case ${Y_KIND[$GI]} in
	host | zone | sysctl | mysysctl) PRIM=edit ;;
	ntp) PRIM="on / off" ;;
	swapdev) PRIM="on / off" ;;
	sched) PRIM=cancel ;;
	oldkernel) PRIM="remove the old" ;;
	mylimit | myswap) PRIM=remove ;;
	modules) PRIM=list ;;
	esac
}

build_details() { # [visible rows]
	local i
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		if ((! LOADED)); then
			det_head reading
			dl_wrap "$DI" "reading this machine…"
		elif [[ -n $QUERY ]]; then
			det_head "no match"
			dl_wrap "$TX" "Nothing matches “${QUERY}”. Esc clears the search."
		else
			det_head "nothing here"
			dl_wrap "$TX" "This system does not tell."
		fi
		return
	fi
	i=$GI
	det_head "${Y_KEY[$i]}"
	det_state "${Y_CODE[$i]}" "${Y_VAL[$i]:-unknown}"
	((${#Y_VAL[$i]} > DET_W - 4)) && det_long value "${Y_VAL[$i]}"
	case ${Y_KIND[$i]} in
	sysctl) [[ -n ${Y_X[$i]} ]] && det_field usual "${Y_X[$i]}" ;;
	mysysctl) det_field file "${Y_X[$i]}" ;;
	ulimit | mylimit) det_field "$([[ ${Y_KIND[$i]} == ulimit ]] && printf hard || printf type)" "${Y_X[$i]}" ;;
	esac
	[[ -n ${Y_NOTE[$i]} ]] && dl_wrap "$TX" "${Y_NOTE[$i]}"
	cta_mark
	prim_label
	dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" "$PRIM"
	case $SHEET in
	0) dl_keys "e|change the hostname" "v|raw" ;;
	1) dl_keys "e|time zone" "t|NTP on / off" "T|test the clock" "v|raw" ;;
	2) dl_keys "e|change a value" "i|add a value" "T|order of the files" "c|old kernels" "U|restore a backup" ;;
	3) dl_keys "i|add a limit" "U|restore a backup" ;;
	4) dl_keys "t|on / off" "i|new swap file" "U|restore a backup" ;;
	6) dl_keys "R|restart / shut down" ;;
	*) dl_keys "v|raw output" ;;
	esac
	det_trim "${1:-0}"
}

sheet_keys() {
	case $SHEET in
	0) KK=("e|hostname" "R|restart" "v|raw") ;;
	1) KK=("e|zone" "t|NTP on/off" "T|test" "v|raw") ;;
	2) KK=("e|edit" "i|add" "d|remove" "T|order" "c|old kernels" "U|backups") ;;
	3) KK=("i|add" "d|remove" "U|backups") ;;
	4) KK=("t|on/off" "i|swap file" "d|remove" "U|backups") ;;
	5) KK=("v|raw") ;;
	6) KK=("R|restart") ;;
	esac
}

sheet_legend() {
	ST_C="  ${GR}●${R}${DI} good  ${R}${YE}●${R}${DI} look at it  ${R}${RE}●${R}${DI} problem${R}"
	ST_P="  ● good  ● look at it  ● problem"
}
sheet_counts() { CNP="$((COUNT - NHEAD)) shown"; }

header_right2() { # cols -> H2 / H2P
	local c=$DI
	if ((! LOADED)); then
		H2P=reading
	elif [[ $F_ntp == no ]]; then
		H2P="clock not in sync" c=$RE
	elif [[ $F_reboot == 1 ]]; then
		H2P="restart needed" c=$YE
	else H2P=${F_host:-$OSK}; fi
	H2="$c$H2P$R"
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((! LOADED)); then
		EMSG="reading…"
	else EMSG="nothing here"; fi
}

on_return() { start_scan; }
render() { sheet_render; }

cmd_label() { # cmd… -> SHOWN, as the user would type it
	local w
	SHOWN=""
	if [[ $1 == as_root ]]; then
		shift
		[[ -n $SUDO ]] && SHOWN="sudo "
	fi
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
		"${B}/${R}              search · ${B}r${R} rescan"
		""
		"${A}change${R}         ${B}e${R} hostname, time zone, kernel value"
		"${A}add${R}            ${B}i${R} kernel value, login limit, swap file"
		"${A}remove${R}         ${B}d${R} what this tool wrote ${DI}·${R} ${B}c${R} old kernels"
		"${A}on / off${R}       ${B}t${R} NTP, a swap device"
		"${A}look${R}           ${B}v${R} raw output ${DI}·${R} ${B}T${R} test the clock, file order"
		"${A}power${R}          ${B}R${R} restart, shut down, cancel"
		"${A}undo${R}           ${B}U${R} restore a backup"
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

# --- Writing files ----------------------------------------------------------------
shq() { SQ=\'${1//\'/\'\\\'\'}\'; }             # text -> SQ, single-quoted for sh

# --- Actions --------------------------------------------------------------------
need_linux() { # key what : 0 on Linux
	action_busy && return 1
	if [[ -n $FX ]]; then
		toast "saved output is shown: nothing to change" "$YE"
		cli_done 1
		return 1
	fi
	[[ $OSK == linux || ${2:-} == any ]] && return 0
	toast "$1: only on Linux" "$YE"
	cli_done 1
	return 1
}

host_ok() { # name : letters, digits, dash; dots between labels
	[[ ${#1} -le 253 && $1 =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$ ]]
}
f_host() {
	host_ok "$new" && return 0
	form_bad new "letters, digits and dashes, dots between parts"
	return 1
}

do_host() { # [name]
	local old=$F_host new=${1:-} a
	need_linux hostname any || return
	if [[ -n $new ]] && ! host_ok "$new"; then
		cli_bad "\"$new\" is not a hostname"
		return
	fi
	if [[ $OSK == linux && -r /etc/hostname ]]; then read -r a </etc/hostname; else a=$old; fi
	if [[ -n $new && $new == "$old" && ${a:-$old} == "$old" ]]; then
		cli_same "the hostname is $new already"
		return
	fi
	term_open "Change the hostname"
	if [[ -z $new ]]; then
		form_new
		form_add new "hostname" text "$old" "short, or the full name"
		form_note "Programs that are running keep the old name until they restart."
		form_run Change f_host || {
			term_close "unchanged"
			return
		}
	fi
	printf '  %s → %s%s%s\n\n' "$old" "$B" "$new" "$R"
	[[ ${a:-$old} == "$old" ]] || printf '  /etc/hostname says %s, which would count from the next start.\n\n' "$a"
	if [[ $new == "$old" && ${a:-$old} == "$old" ]] || ! confirm_yes "  Change it? [y/N] "; then
		term_close "unchanged"
		return
	fi
	case $OSK in
	macos)
		run_shown as_root scutil --set HostName "$new" && run_shown as_root scutil --set LocalHostName "${new%%.*}" && run_shown as_root scutil --set ComputerName "${new%%.*}"
		;;
	windows)
		run_shown nt_nopc powershell.exe -NoProfile -NonInteractive -Command "Rename-Computer -NewName '$new' -Force -ErrorAction Stop"
		;;
	*)
		if [[ -d /run/systemd/system ]] && command -v hostnamectl >/dev/null 2>&1; then
			run_shown as_root hostnamectl set-hostname "$new"
		else
			# Live first: when that fails, the file has not changed either.
			wf_new <<<"$new"
			if [[ -n $TMPF ]] && run_shown as_root hostname "$new"; then
				wf_put "$TMPF" /etc/hostname
				RC=$?
				((RC)) && run_shown as_root hostname "$old" && RC=1
			else RC=1; fi
			rm -f -- "$TMPF"
		fi
		;;
	esac
	a=$RC
	if ((a == 0)) && [[ $OSK == linux ]]; then fix_hosts "$old" "$new"; fi
	if ((a)); then
		term_close "the hostname was not changed" "$RE"
	else term_close "the hostname is $new$([[ $OSK == windows ]] && printf ' after a restart')" "$GR"; fi
}

fix_hosts() { # old new : a name that does not resolve makes sudo slow
	local l ip="" x
	[[ -r /etc/hosts ]] || return 0
	while IFS= read -r l; do
		x=" ${l//$'\t'/ } "
		[[ $l != \#* && ( $x == *" $1 "* || $x == *" $1."* ) ]] && ip=${l%%[[:space:]]*}
	done </etc/hosts
	[[ -n $ip ]] || return 0
	printf '\n  /etc/hosts still has the old name (%s %s).\n' "$ip" "$1"
	confirm_yes "  Add the new one there? [y/N] " || return 0
	run_shown bash "$ROOT_DIR/cli.sh" hosts add "$ip" "$2" --yes
	RC=0
}

zone_ok() { # name : 0 when the system has it
	[[ $1 =~ ^[A-Za-z0-9_+./\ ()-]+$ && $1 != *..* && $1 != /* ]] || return 1
	[[ $OSK == windows ]] && return 0
	[[ -f /usr/share/zoneinfo/$1 && $(head -c 4 "/usr/share/zoneinfo/$1" 2>/dev/null) == TZif ]]
}
f_zone() {
	zone_ok "$new" && return 0
	form_bad new "no such time zone here"
	return 1
}

do_zone() { # [zone]
	local old=$F_zone new=${1:-}
	need_linux "time zone" any || return
	if [[ $OSK != windows && ! -d /usr/share/zoneinfo ]]; then
		toast "no time zones are installed (package tzdata)" "$RE"
		cli_done 1
		return
	fi
	if [[ -n $new ]] && ! zone_ok "$new"; then
		cli_bad "\"$new\" is no time zone here"
		return
	fi
	if [[ -n $new && $new == "$old" ]]; then
		cli_same "the time zone is $new already"
		return
	fi
	term_open "Change the time zone"
	if [[ -z $new ]]; then
		form_new
		form_add new "time zone" text "$old" "$([[ $OSK == windows ]] && printf 'as in: tzutil /l' || printf 'e.g. Europe/Berlin, UTC')"
		form_run Change f_zone || {
			term_close "unchanged"
			return
		}
	fi
	printf '  %s → %s%s%s\n\n' "${old:-unknown}" "$B" "$new" "$R"
	if [[ $new == "$old" ]] || ! confirm_yes "  Change it? [y/N] "; then
		term_close "unchanged"
		return
	fi
	case $OSK in
	macos) run_shown as_root systemsetup -settimezone "$new" ;;
	windows) run_shown nt_nopc tzutil.exe /s "$new" ;;
	*)
		if [[ -d /run/systemd/system ]]; then
			run_shown as_root timedatectl set-timezone "$new"
		else
			run_shown as_root ln -sfn "/usr/share/zoneinfo/$new" /etc/localtime
			if ((RC == 0)) && [[ -e /etc/timezone ]]; then
				if ! wf_new <<<"$new" || ! wf_put "$TMPF" /etc/timezone; then
					[[ -n $TMPF ]] && rm -f -- "$TMPF"
					cli_done 1
					term_close "the time zone is $new, but /etc/timezone still says the old one" "$RE"
					return
				fi
				rm -f -- "$TMPF"
			fi
		fi
		;;
	esac
	if ((RC)); then term_close "the time zone was not changed" "$RE"; else term_close "the time zone is $new" "$GR"; fi
}

do_ntp() { # [on|off]
	local w=${1:-}
	need_linux NTP any || return
	if [[ $OSK == windows ]] || { [[ $OSK == linux ]] && ! [[ -d /run/systemd/system ]]; }; then
		toast "switch the time service ($([[ $OSK == windows ]] && printf W32Time || printf 'chronyd, ntpd')) in the services tool" "$YE"
		cli_done 1
		return
	fi
	if [[ -z $w ]]; then if [[ $F_ntpd == yes ]]; then w=off; else w=on; fi; fi
	if [[ $F_ntpd == yes && $w == on || $F_ntpd == no && $w == off ]]; then
		cli_same "NTP is $w already"
		return
	fi
	term_open "Switch NTP $w"
	[[ $w == off ]] && printf '  The clock drifts without it: certificates, logins and logs go wrong.\n\n'
	if ! confirm_yes "  Switch it $w? [y/N] "; then
		term_close "unchanged"
		return
	fi
	if [[ $OSK == macos ]]; then
		run_shown as_root systemsetup -setusingnetworktime "$w"
	else run_shown as_root timedatectl set-ntp "$([[ $w == on ]] && printf true || printf false)"; fi
	if ((RC)); then term_close "NTP was not switched" "$RE"; else term_close "NTP is $w" "$GR"; fi
}

s_ok() { # key value : 0, or SW says what is wrong
	SW=""
	if ! s_path "$1"; then
		SW="not a kernel value name"
	elif [[ ! -e $SP ]]; then
		SW="this kernel has no $1"
	elif [[ -z $2 || ${#2} -gt 200 || ! $2 =~ ^[A-Za-z0-9\ ._:/,+-]+$ ]]; then SW="letters, digits and . _ : / , + - only"; fi
	[[ -z $SW ]]
}
f_sysctl() {
	s_ok "$key" "$val" && return 0
	if [[ $SW == letters* ]]; then form_bad val "$SW"; else form_bad key "$SW"; fi
	return 1
}

conf_with() { # key value ("" = without it) : SYSCTL_FILE (-> WF_OLD) with that line -> TMPF
	local l k done=0
	wf_get "$SYSCTL_FILE" || return 1
	wf_new < <(
		if [[ -n $WF_OLD ]]; then
			while IFS= read -r l || [[ -n $l ]]; do
				k=${l%%=*}
				if [[ $l == *=* && ${k//[[:space:]]/} == "$1" ]]; then
					[[ -n $2 ]] && ((! done)) && printf '%s = %s\n' "$1" "$2"
					done=1
				else printf '%s\n' "$l"; fi
			done < <(printf '%s' "$WF_OLD")
		else printf '# Kernel values set with the toolbox (system tool). Read at every start.\n'; fi
		[[ -n $2 ]] && ((! done)) && printf '%s = %s\n' "$1" "$2"
		:
	)
}

undo_text() { # key old : sh that puts the value back -> UT ; UTF adds the file
	local f v
	UT="r=0"
	s_path "$1"
	put_val "$SP" "$2"
	# ip_forward and the "all" keys overwrite the value of every interface.
	case $1 in
	net.ipv4.ip_forward | net.ipv4.conf.all.forwarding) for f in /proc/sys/net/ipv4/conf/*/forwarding /proc/sys/net/ipv4/conf/all/accept_redirects; do rw_rd "$f" && put_val "$f" "$V"; done ;;
	net.ipv[46].conf.all.*)
		v=${SP#*/conf/all/}
		for f in "${SP%/all/*}"/*/"$v"; do [[ $f != "$SP" ]] && rw_rd "$f" && put_val "$f" "$V"; done
		;;
	esac
}
put_val() { # proc-file value : added to UT, and read back (busybox says nothing when it fails)
	local q
	shq "$1"
	q=$SQ
	shq "$2"
	UT+="; printf '%s\\n' $SQ >$q || r=1; [ \"\$(tr '\\t' ' ' <$q)\" = $SQ ] || r=1"
}

do_sysctl() { # [key [value]] : e on a row, i, or the verb
	local key=${1:-} val=${2:-} old rest="" n=0
	need_linux "kernel values" || return
	if [[ -n $val ]]; then
		if ! s_ok "$key" "$val"; then
			cli_bad "$key: $SW"
			return
		fi
	fi
	un_waits && return
	term_open "Kernel value${key:+ — $key}"
	if [[ -z $val ]]; then
		[[ -n $key ]] && s_path "$key" && rw_rd "$SP" && val=${V//$'\t'/ }
		form_new
		[[ -n $key ]] || form_add key "name" text "" "e.g. net.core.somaxconn"
		form_add val "value" text "$val" ""
		form_note "It is set at once and written to $SYSCTL_FILE for every start."
		form_note "A net.* value undoes itself after ${SYS_ROLLBACK} s unless you keep it: it can cut your connection."
		form_run Set f_sysctl || {
			term_close "unchanged"
			return
		}
	fi
	s_path "$key"
	if [[ -r $SP ]]; then rw_rd "$SP"; elif ! V=$(as_root cat "$SP"); then
		cli_done 1
		term_close "$key cannot be read, so it could not be undone: nothing changed" "$RE"
		return
	fi
	old=${V//$'\t'/ }
	if [[ $key == *.disable_ipv6 && $val != 0 && ${SSH_CONNECTION:-} == *:* ]]; then
		cli_done 1
		term_close "this session runs over IPv6: it would end, and its address does not come back" "$RE"
		return
	fi
	conf_with "$key" "$val" || {
		term_close "nothing changed" "$RE"
		return
	}
	if [[ $old == "$val" ]] && cmp -s "$TMPF" <(printf '%s' "$WF_OLD"); then
		rm -f -- "$TMPF"
		if ((CLI_ON)); then cli_same "$key is $val already"; else term_close "$key is $val already"; fi
		return
	fi
	printf '  %s: %s → %s%s%s\n' "$key" "$old" "$B" "$val" "$R"
	if [[ $key == net.* && -n ${SSH_CONNECTION:-} ]] && ((CLI_ON && ! CLI_TTY)) && [[ $GATE == "" ]]; then
		rm -f -- "$TMPF"
		cli_bad "over SSH a net.* value needs a terminal, so that it can undo itself"
		term_close ""
		return
	fi
	[[ $key == *.disable_ipv6 ]] && printf '  %sThe undo sets the value back, but not the IPv6 addresses and routes that go with it.%s\n' "$YE" "$R"
	if ! confirm_yes "  Set it, now and for every start? [y/N] "; then
		rm -f -- "$TMPF"
		term_close "unchanged"
		return
	fi
	undo_text "$key" "$old"
	if [[ $key == net.* && $GATE == "" ]] && ((! CLI_ON || CLI_TTY)); then
		for n in "$STATE_DIR"/rollback-*.sh; do # of timers that are over
			n=${n%.sh}
			[[ -e $n.sh && ! -e $n.token ]] && rm -f -- "$n.sh" "$n.conf" "$n.at"
		done
		n=0
		wf_stamp
		rest=$UT
		if [[ -e $SYSCTL_FILE ]]; then
			mkdir -p "$STATE_DIR" && (umask 077 && printf '%s' "$WF_OLD" >"$STATE_DIR/rollback-$STAMP.conf") || {
				rm -f -- "$TMPF"
				term_close "no copy of $SYSCTL_FILE could be made: nothing changed" "$RE"
				return
			}
			shq "$STATE_DIR/rollback-$STAMP.conf"
			rest+="; cat $SQ >$SYSCTL_FILE || r=1"
		else rest+="; rm -f $SYSCTL_FILE || r=1"; fi
		rest+='; [ $r = 0 ]'
		if un_pending || ! un_arm "$rest" "$STAMP"; then
			rm -f -- "$TMPF"
			term_close "no undo timer could be started: nothing changed" "$RE"
			return
		fi
	fi
	if run_shown as_root sysctl -w "$key=$val"; then
		wf_put "$TMPF" "$SYSCTL_FILE" || n=2
	else n=1; fi
	rm -f -- "$TMPF"
	if ((UN_ON)); then
		if ((n)); then
			cli_done 1
			if un_now; then term_close "$key was not changed" "$RE"; else term_close "$key: the undo failed, look at it" "$RE"; fi
		else un_keep "$key = $val"; fi
	elif ((n == 2)); then
		run_shown as_root sh -c "$UT; [ \$r = 0 ]"
		cli_done 1
		term_close "$key was not changed" "$RE"
	elif ((n)); then
		term_close "the kernel refused it" "$RE"
	else term_close "$key is $val" "$GR"; fi
}

do_unset() { # [key] : take a value out of our file; it stays until the next start
	local key=${1:-}
	need_linux "kernel values" || return
	un_waits && return
	conf_with "$key" "" || return
	if [[ -z $WF_OLD ]] || cmp -s "$TMPF" <(printf '%s' "$WF_OLD"); then
		rm -f -- "$TMPF"
		cli_same "$key is not in $SYSCTL_FILE"
		return
	fi
	term_open "Remove $key"
	wf_diff "$SYSCTL_FILE" "$TMPF"
	printf '  The value in use stays until the next restart.\n'
	if ! confirm_yes "  Take it out of $SYSCTL_FILE? [y/N] "; then
		term_close "unchanged"
	elif wf_put "$TMPF" "$SYSCTL_FILE"; then
		term_close "$key removed" "$GR"
	else term_close "not removed" "$RE"; fi
	rm -f -- "$TMPF"
}

f_limit() {
	[[ $who =~ ^(\*|[@%]?[a-z_][a-z0-9_.-]{0,31})$ ]] || {
		form_bad who "a user, @group, or * for everybody"
		return 1
	}
	if ! [[ $val =~ ^([0-9]{1,18}|unlimited)$ ]]; then
		form_bad val "a number, or unlimited"
		return 1
	fi
	[[ $val == unlimited && $item != priority ]] && return 0
	# Values with which nobody could log in any more.
	local lo=0 hi="" n
	case $item in
	nofile)
		lo=256
		rw_rd /proc/sys/fs/nr_open
		hi=${V:-1048576}
		;;
	nproc) lo=100 ;;
	as) lo=1048576 ;;
	stack) lo=1024 ;;
	fsize) lo=1048576 ;;
	priority) hi=19 ;;
	esac
	if [[ $val == unlimited ]]; then n=-1; else n=$((10#$val)); fi
	((n >= lo)) && [[ -z $hi || $n -le $hi ]] && return 0
	if [[ -n $hi ]]; then form_bad val "$item: $lo to $hi, or logins fail"; else form_bad val "$item: at least $lo, or logins fail"; fi
	return 1
}

do_limit() { # i on LIMITS
	local who="" typ="" item="" val="" l a b c
	need_linux limits || return
	if [[ ! -d /etc/security ]]; then
		toast "this system has no /etc/security (PAM limits)" "$YE"
		return
	fi
	term_open "Add a login limit"
	form_new
	form_add who "for" text "*" "a user, @group, or * for everybody (not root)"
	form_add item "what" pick nofile "" "nofile|nproc|memlock|stack|core|fsize|as|priority"
	form_add typ "type" pick "both" "" "both|soft|hard"
	form_add val "value" text "65535" "a number, or unlimited; memlock, stack, fsize and as are in KB"
	form_note "It counts from the next login. Services do not read it: they have LimitNOFILE= in their unit."
	form_run Add f_limit || {
		term_close "unchanged"
		return
	}
	[[ $typ == both ]] && typ=-
	wf_get "$LIMITS_FILE" || {
		term_close "nothing changed" "$RE"
		return
	}
	wf_new < <(
		if [[ -n $WF_OLD ]]; then
			while IFS= read -r l || [[ -n $l ]]; do
				read -r a b c _ <<<"$l"
				[[ "$a $b $c" == "$who $typ $item" ]] || printf '%s\n' "$l"
			done < <(printf '%s' "$WF_OLD")
		else printf '# Login limits set with the toolbox (system tool).\n'; fi
		printf '%s %s %s %s\n' "$who" "$typ" "$item" "$val"
	)
	if wf_put "$TMPF" "$LIMITS_FILE"; then term_close "$item for $who: $val from the next login" "$GR"; else term_close "not written" "$RE"; fi
	rm -f -- "$TMPF"
}

drop_line() { # file line what : take one line out, after a yes
	local l
	term_open "Remove $3"
	wf_get "$1" && wf_new < <(while IFS= read -r l || [[ -n $l ]]; do
		read -r -a a_ <<<"$l"
		[[ ${a_[*]:-} == "$2" ]] || printf '%s\n' "$l"
	done < <(printf '%s' "$WF_OLD")) || {
		term_close "nothing changed" "$RE"
		return
	}
	wf_diff "$1" "$TMPF"
	if ! confirm_yes "  Remove it? [y/N] "; then
		term_close "unchanged"
	elif wf_put "$TMPF" "$1"; then
		term_close "$3 removed" "$GR"
	else term_close "not removed" "$RE"; fi
	rm -f -- "$TMPF"
}

f_swap() {
	local d
	d=${path%/*}
	[[ $path =~ ^/[A-Za-z0-9_./-]+$ && $path != */ && $path != *..* ]] || {
		form_bad path "a full path, letters, digits and . _ - only"
		return 1
	}
	[[ -d ${d:-/} ]] || {
		form_bad path "no such folder"
		return 1
	}
	[[ -e $path ]] && {
		form_bad path "that exists already"
		return 1
	}
	[[ $size =~ ^[1-9][0-9]{0,5}$ ]] && return 0
	form_bad size "whole megabytes"
	return 1
}

do_swapfile() { # i on SWAP
	local path="" size="" fs free d
	need_linux "swap files" || return
	term_open "New swap file"
	form_new
	form_add path "file" text /swapfile "on a disk of this machine"
	form_add size "size (MB)" text 2048 "as much as the memory, up to 4096, is common"
	form_note "It is used at once and at every start (a line in /etc/fstab)."
	form_run Create f_swap || {
		term_close "unchanged"
		return
	}
	d=${path%/*}
	fs=$(stat -f -c %T "${d:-/}" 2>/dev/null)
	case $fs in
	btrfs | zfs | tmpfs | ramfs | overlay* | nfs* | fuse* | cifs | smb* | UNKNOWN*794c7630*)
		printf '  %s✖ A swap file cannot be made this way on %s.%s\n' "$RE" "$fs" "$R"
		term_close "no swap file on $fs" "$RE"
		return
		;;
	esac
	free=$(df -Pk "${d:-/}" 2>/dev/null | awk 'NR == 2 { print int($4 / 1024) }')
	if [[ $free =~ ^[0-9]+$ ]] && ((free < size + size / 10)); then
		term_close "only $free MB are free there" "$RE"
		return
	fi
	printf '  %s MB in %s, on %s\n\n' "$size" "$path" "$fs"
	if ! confirm_yes "  Create it, switch it on and add it to /etc/fstab? [y/N] "; then
		term_close "unchanged"
		return
	fi
	wf_get /etc/fstab || {
		term_close "no swap file was made" "$RE"
		return
	}
	# The mode comes first: memory of every program ends up in it.
	if run_shown as_root sh -c 'umask 077; dd if=/dev/zero of="$1" bs=1048576 count="$2"' sh "$path" "$size" &&
		run_shown as_root mkswap "$path" && run_shown as_root swapon "$path"; then
		wf_new < <(
			printf '%s' "${WF_OLD:+${WF_OLD%$'\n'}$'\n'}"
			printf '%s\n%s none swap sw 0 0\n' "$SWAP_MARK" "$path"
		)
		if wf_put "$TMPF" /etc/fstab; then term_close "$path is in use" "$GR"; else term_close "$path is in use, but not in /etc/fstab" "$YE"; fi
		rm -f -- "$TMPF"
	else
		run_shown as_root rm -f -- "$path"
		cli_done 1
		term_close "no swap file was made" "$RE"
	fi
}

swap_used() { # name -> SU: KB in use now ; 1 = it is off
	local a b d
	SU=0
	d=$(swap_dev "$1")
	while read -r a _ _ b _; do [[ ${a//\\040/ } == "$1" || ${a//\\040/ } == "$d" ]] && SU=$b && return 0; done </proc/swaps
	return 1
}

swap_fits() { # name : 0 when memory can take back what is in it
	local k a av=0
	swap_used "$1" || return 0
	while read -r k a _; do [[ $k == MemAvailable: ]] && av=$a; done </proc/meminfo
	((av > SU + SU / 10 + 65536)) && return 0
	kb_human "$SU"
	a=$KBH
	kb_human "$av"
	toast "$1 holds $a, only $KBH of memory is available: programs would be killed" "$RE"
	cli_done 1
	return 1
}

do_swap() { # name on|off
	need_linux swap || return
	if [[ $1 != /* && ! $1 =~ ^(UUID|LABEL|PARTUUID|PARTLABEL)=. ]] || { ! swap_used "$1" && [[ ! -e $(swap_dev "$1") ]]; }; then
		cli_bad "$1 is no swap file or device here"
		return
	fi
	if [[ $2 == off ]]; then
		swap_used "$1" || {
			cli_same "$1 is off already"
			return
		}
		swap_fits "$1" || return
	elif swap_used "$1"; then
		cli_same "$1 is on already"
		return
	fi
	term_open "Switch $1 $2"
	[[ $2 == off ]] && printf '  What is in it goes back to memory; that can take a while. The next start\n  switches it on again while it is in /etc/fstab.\n\n'
	if ! confirm_yes "  Switch it $2? [y/N] "; then
		term_close "unchanged"
	elif run_shown as_root "swap$2" "$1"; then
		term_close "$1 is $2" "$GR"
	else term_close "$1: that did not work" "$RE"; fi
}

rm_swapfile() { # path : only one this tool made
	local l mark=""
	swap_fits "$1" || return
	term_open "Remove the swap file $1"
	wf_get /etc/fstab && wf_new < <(while IFS= read -r l || [[ -n $l ]]; do
		if [[ $l == "$SWAP_MARK"* ]]; then
			mark=$l
			continue
		fi
		if [[ -n $mark ]]; then
			mark=""
			[[ $l == "$1 none swap "* ]] && continue
			printf '%s\n' "$SWAP_MARK"
		fi
		printf '%s\n' "$l"
	done < <(printf '%s' "$WF_OLD")) || {
		term_close "nothing changed" "$RE"
		return
	}
	wf_diff /etc/fstab "$TMPF"
	if ! confirm_yes "  Switch it off, delete $1 and its line in /etc/fstab? [y/N] "; then
		term_close "unchanged"
	elif { ! swap_used "$1" || run_shown as_root swapoff "$1"; } && wf_put "$TMPF" /etc/fstab && run_shown as_root rm -- "$1"; then
		term_close "$1 is gone" "$GR"
	else term_close "$1 was not removed" "$RE"; fi
	rm -f -- "$TMPF"
}

do_kernels() { # c
	local i v l p
	local -a old=() pk=() cmd=()
	need_linux "old kernels" || return
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == oldkernel ]] && old+=("${Y_ARG[$i]}"); done
	if ((! ${#old[@]})); then
		toast "no old kernel is installed" "$GR"
		return
	fi
	term_open "Remove old kernels"
	if command -v dpkg-query >/dev/null 2>&1; then
		# shellcheck disable=SC2016
		while IFS='|' read -r p l; do
			[[ $l == ii* ]] || continue
			for v in "${old[@]}"; do [[ $p == linux-*-"$v" ]] && pk+=("$p"); done
		done < <(dpkg-query -W -f '${Package}|${db:Status-Abbrev}\n' 'linux-image-*' 'linux-headers-*' 'linux-modules-*' 2>/dev/null)
		cmd=(env DEBIAN_FRONTEND=noninteractive apt-get -y purge)
	else
		while IFS='|' read -r p l; do
			case $p in kernel | kernel-core | kernel-modules* | kernel-devel*) ;; *) continue ;; esac
			for v in "${old[@]}"; do [[ $l == "$v" ]] && pk+=("$p-$l"); done
		done < <(rpm -qa --qf '%{NAME}|%{VERSION}-%{RELEASE}.%{ARCH}\n' 'kernel*' 2>/dev/null)
		if command -v dnf >/dev/null 2>&1; then cmd=(dnf -y remove); elif command -v zypper >/dev/null 2>&1; then cmd=(zypper -n remove); else cmd=(yum -y remove); fi
	fi
	# Read again: the running kernel is never on the list, whatever the scan said.
	rw_rd /proc/sys/kernel/osrelease
	for p in ${pk[@]+"${pk[@]}"}; do
		if [[ $p == *"$V" ]]; then
			term_close "$p belongs to the running kernel: nothing removed" "$RE"
			return
		fi
	done
	if ((! ${#pk[@]})); then
		term_close "no package was found for them" "$YE"
		return
	fi
	printf '  Running: %s. It stays, and so does everything newer.\n\n' "$V"
	printf '    %s\n' "${pk[@]}"
	printf '\n'
	if ! confirm_yes "  Remove these ${#pk[@]} packages? [y/N] "; then
		term_close "unchanged"
	elif run_shown as_root "${cmd[@]}" "${pk[@]}"; then
		term_close "old kernels removed" "$GR"
	else term_close "that did not work" "$RE"; fi
}

when_ok() { [[ $1 =~ ^(now|\+[0-9]{1,4}|([01]?[0-9]|2[0-3]):[0-5][0-9])$ ]]; }
f_power() {
	[[ $act == cancel* ]] && return 0
	when_ok "$at" && return 0
	form_bad at "now, +10 (minutes) or 23:30"
	return 1
}

do_power() { # [reboot|shutdown|cancel [when]]
	local act=${1:-} at=${2:-now} h=${F_host%%.*} a w s n
	local -a cmd=()
	need_linux power any || return
	rw_rd /proc/sys/kernel/hostname
	h=${h:-${V%%.*}}
	h=${h:-${HOSTNAME:-}}
	if [[ -z $h ]]; then # its name is what is typed to confirm
		toast "this machine has no name to confirm with: restart it from the shell" "$RE"
		cli_done 1
		return
	fi
	if [[ -n $act ]] && ! when_ok "$at"; then
		cli_bad "\"$at\": now, +10 (minutes) or 23:30"
		return
	fi
	if [[ $act == cancel ]]; then term_open "Cancel the scheduled shutdown"; else term_open "Restart or shut down $h"; fi
	if [[ -z $act ]]; then
		form_new
		form_add act "do" pick restart "" "restart|shut down|cancel a scheduled one"
		form_add at "when" text now "now, +10 (minutes), or a time like 23:30"
		form_run Next f_power || {
			term_close "unchanged"
			return
		}
	fi
	case $act in cancel*) act=cancel ;; "shut down" | shutdown) act=shutdown ;; *) act=reboot ;; esac
	if [[ $act == cancel ]]; then
		case $OSK in
		windows) cmd=(nt_nopc shutdown.exe /a) ;;
		macos) cmd=(as_root killall shutdown) ;;
		*) cmd=(as_root shutdown -c) ;;
		esac
		if ! confirm_yes "  Cancel it? [y/N] "; then
			term_close "unchanged"
		elif run_shown "${cmd[@]}"; then
			term_close "cancelled" "$GR"
		else term_close "nothing was cancelled" "$YE"; fi
		return
	fi
	w=restart
	[[ $act == shutdown ]] && w="shut down"
	if [[ $OSK == windows ]]; then
		case $at in
		now) s=0 ;;
		+*) s=$((10#${at#+} * 60)) ;;
		*)
			n=$(date +%H:%M:%S)
			s=$(((10#${at%:*} * 60 + 10#${at#*:}) * 60 - (10#${n%%:*} * 3600 + 10#${n:3:2} * 60 + 10#${n:6})))
			((s < 0)) && s=$((s + 86400))
			;;
		esac
		cmd=(nt_nopc shutdown.exe "$([[ $act == reboot ]] && printf /r || printf /s)" /t "$s")
	elif command -v shutdown >/dev/null 2>&1; then
		cmd=(as_root shutdown "$([[ $act == reboot ]] && printf -- -r || printf -- -h)" "$at")
	elif [[ $at == now ]]; then
		cmd=(as_root "$([[ $act == reboot ]] && printf reboot || printf poweroff)")
	else
		cli_done 1
		term_close "no shutdown program here: only \"now\" works" "$YE"
		return
	fi
	printf '  %s%s will %s: %s.%s\n' "$YE" "$h" "$w" "$at" "$R"
	[[ -n ${SSH_CONNECTION:-} ]] && printf '  %sYou are connected over SSH: this session ends%s.%s\n' "$YE" "$([[ $act == shutdown ]] && printf ', and you cannot switch it on again from here')" "$R"
	printf '\n'
	ask_name a "  Type $h to go on: " "$h"
	if [[ -z $a || $a != "$h" ]]; then
		cli_done 1
		term_close "nothing done"
	elif run_shown "${cmd[@]}"; then
		if [[ $at == now ]]; then term_close "$h will $w now" "$YE"; else term_close "$h will $w: $at" "$YE"; fi
	else term_close "that did not work" "$RE"; fi
}

do_restore() { # U : one of our backups
	local n f t pick=""
	need_linux backups || return
	un_waits && return
	wf_backups 'fstab.*' '90-toolbox.conf.*' 'hostname.*' 'timezone.*'
	if [[ -z $WF_LIST ]]; then
		toast "no backups yet: one is made before every change of a file" "$TX"
		return
	fi
	term_open "Restore a backup"
	form_new
	form_add pick "backup" pick "" "name, date and time" "$WF_LIST"
	form_run Show || {
		term_close "unchanged"
		return
	}
	wf_open "$WF_DIR/$pick" || {
		term_close "nothing changed: the backup cannot be read" "$RE"
		return
	}
	f=$TMPF
	case $pick in
	fstab.*) t=/etc/fstab ;;
	hostname.*) t=/etc/hostname ;;
	timezone.*) t=/etc/timezone ;;
	*) # sysctl and limits files have the same name: a sysctl line has a "="
		t=""
		[[ -s $f ]] && t=$LIMITS_FILE
		while IFS= read -r n; do [[ $n != \#* && $n == *=* || $n == "# Kernel values"* ]] && t=$SYSCTL_FILE; done <"$f"
		;;
	esac
	if [[ -z $t ]]; then
		rm -f -- "$TMPF"
		term_close "nothing changed: this backup is empty" "$YE"
		return
	fi
	if [[ -e $t ]] && cmp -s "$f" "$t"; then
		rm -f -- "$TMPF"
		term_close "$t is the same already"
		return
	fi
	printf '  %s\n' "$t"
	if [[ -e $t ]]; then wf_diff "$t" "$f"; fi
	if ! confirm_yes "  Put it back? [y/N] "; then
		term_close "unchanged"
	elif wf_put "$f" "$t"; then
		term_close "$t restored$([[ $t == "$SYSCTL_FILE" ]] && printf '; its values count from the next start')" "$GR"
	else term_close "not restored" "$RE"; fi
	rm -f -- "$TMPF"
}

raw_one() { # cmd… : its output under its name, when it exists
	command -v "$1" >/dev/null 2>&1 || return 0
	printf '=== %s\n' "$*"
	"$@" 2>&1 </dev/null
	printf '\n'
}

show_raw() { # sheet
	case $OSK:$1 in
	windows:1)
		raw_one nt_nopc w32tm.exe /query /status /verbose
		nt_nopc w32tm.exe /query /peers
		;;
	windows:*) sys_ps ;;
	macos:0) raw_one sw_vers && raw_one uname -a && raw_one scutil --dns ;;
	macos:1) raw_one date && raw_one sntp time.apple.com ;;
	macos:2 | macos:3) raw_one sysctl -a && raw_one launchctl limit ;;
	macos:4) raw_one sysctl vm.swapusage && raw_one vm_stat ;;
	macos:5) raw_one system_profiler SPHardwareDataType SPMemoryDataType SPStorageDataType ;;
	macos:6) raw_one pmset -g ;;
	*:0) raw_one hostnamectl && raw_one uname -a && raw_one cat /etc/os-release && raw_one last reboot ;;
	*:1) raw_one timedatectl && raw_one timedatectl timesync-status && raw_one chronyc tracking && raw_one chronyc sources -v && raw_one ntpq -p ;;
	*:2) raw_one sysctl -a ;;
	*:3) raw_one ulimit -a && raw_one systemctl show -p DefaultLimitNOFILE -p DefaultLimitNPROC -p DefaultTasksMax ;;
	*:4) raw_one free -m && raw_one cat /proc/swaps && raw_one cat /proc/meminfo ;;
	*:5) raw_one lscpu && raw_one lsblk && raw_one sensors && raw_one lspci && as_root sh -c 'command -v dmidecode >/dev/null && dmidecode' ;;
	*:6) raw_one last -x && raw_one cat /run/systemd/shutdown/scheduled ;;
	esac
}

show_order() { # which sysctl files count, in the order they are read; the last one wins
	local f n l k
	local -a fs=()
	printf 'Files are read in this order; for a name that is in several, the last one counts.\n\n'
	for f in /usr/lib/sysctl.d /lib/sysctl.d /usr/local/lib/sysctl.d /run/sysctl.d /etc/sysctl.d; do
		[[ -d $f && ! -L ${f%/*} ]] || continue
		for n in "$f"/*.conf; do [[ -r $n ]] && fs+=("${n##*/}|$n"); done
	done
	# The same file name in /etc hides the one in /usr/lib.
	{
		for n in ${fs[@]+"${fs[@]}"}; do printf '%s\n' "$n"; done | awk -F'|' '{ p[$1] = $2 } END { for (k in p) print k "|" p[k] }' | LC_ALL=C sort
		# systemd reads only the folders; Debian links sysctl.conf into one.
		[[ -r /etc/sysctl.conf && ! -d /run/systemd/system ]] && printf 'zz|/etc/sysctl.conf\n'
	} | while IFS='|' read -r k f; do
		printf '%s\n' "$f"
		while IFS= read -r l || [[ -n $l ]]; do [[ $l == *=* && $l != [\#\;]* ]] && printf '    %s\n' "$l"; done <"$f"
	done
}

show_clock() { # asks a time server; changes nothing
	case $OSK in
	windows) nt_nopc w32tm.exe /stripchart /computer:time.windows.com /samples:3 /dataonly ;;
	macos) sntp time.apple.com ;;
	*)
		if command -v chronyc >/dev/null 2>&1 && chronyc -n tracking 2>/dev/null; then
			chronyc -n sources
		elif command -v timedatectl >/dev/null 2>&1 && timedatectl timesync-status 2>/dev/null; then
			:
		elif command -v ntpdate >/dev/null 2>&1; then
			ntpdate -q pool.ntp.org
		elif command -v sntp >/dev/null 2>&1; then
			sntp pool.ntp.org
		elif command -v ntpd >/dev/null 2>&1 && ntpd --help 2>&1 | grep -qi busybox; then
			ut_tmo 10 ntpd -d -n -q -w -p pool.ntp.org
		else echo "no program here can ask a time server (chrony, systemd-timesyncd, ntpdate or sntp)"; fi
		;;
	esac
}

do_raw() { # v
	local s=$SHEET
	need_linux raw any || return
	term_open "${SHEET_FULL[$s]}, raw"
	page show_raw "$s"
	term_close
}

do_test() { # T
	case $SHEET in
	1)
		need_linux test any || return
		term_open "Test the clock"
		page show_clock
		term_close
		;;
	2)
		need_linux "sysctl files" || return
		term_open "The sysctl files"
		page show_order
		term_close
		;;
	*) not_here T "it tests the clock (TIME) and shows the order of the sysctl files (KERNEL)" ;;
	esac
}

do_edit() { # e
	case $SHEET in
	0) do_host ;;
	1) do_zone ;;
	*)
		if sel_gi && [[ ${Y_KIND[$GI]} == *sysctl ]]; then do_sysctl "${Y_KEY[$GI]}"; else not_here e "it changes the hostname, the time zone and kernel values"; fi
		;;
	esac
}

do_new() { # i
	case $SHEET in
	2) do_sysctl ;;
	3) do_limit ;;
	4) do_swapfile ;;
	*) not_here i "it adds a kernel value, a login limit or a swap file" ;;
	esac
}

do_remove() { # d
	sel_gi || return
	case ${Y_KIND[$GI]} in
	mysysctl) do_unset "${Y_KEY[$GI]}" ;;
	mylimit) need_linux limits && drop_line "$LIMITS_FILE" "${Y_ARG[$GI]}" "${Y_ARG[$GI]}" ;;
	myswap) need_linux swap && rm_swapfile "${Y_ARG[$GI]}" ;;
	*) not_here d "it removes only what this tool wrote" ;;
	esac
}

do_toggle() { # t
	if ((SHEET == 1)); then
		do_ntp
	elif sel_gi && [[ ${Y_KIND[$GI]} == swapdev ]]; then
		if [[ ${Y_VAL[$GI]} == on ]]; then do_swap "${Y_ARG[$GI]}" off; else do_swap "${Y_ARG[$GI]}" on; fi
	else not_here t "it switches NTP (TIME) and swap devices (SWAP)"; fi
}

show_mods() { sort /proc/modules | awk '{ printf "%-28s %9d KB   %s\n", $1, $2 / 1024, ($4 == "-" ? "" : "used by " $4) }'; }

activate() { # Enter / o / second click
	action_busy && return
	sel_gi || return
	case ${Y_KIND[$GI]} in
	host) do_host ;;
	zone) do_zone ;;
	ntp) do_ntp ;;
	sysctl | mysysctl) do_sysctl "${Y_KEY[$GI]}" ;;
	swapdev) do_toggle ;;
	mylimit | myswap) do_remove ;;
	oldkernel) do_kernels ;;
	sched) do_power cancel ;;
	modules)
		need_linux modules || return
		term_open "Loaded kernel modules"
		page show_mods
		term_close
		;;
	*) do_raw ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) && case "$EV" in
	KEY:e) do_edit ;;
	KEY:i) do_new ;;
	KEY:d) do_remove ;;
	KEY:t) do_toggle ;;
	KEY:T) do_test ;;
	KEY:R) do_power ;;
	KEY:c) do_kernels ;;
	KEY:v) do_raw ;;
	KEY:U) do_restore ;;
	KEY:r) action_busy || start_scan "rescanned" ;;
	esac
	return 0
}

# --- Without a terminal -----------------------------------------------------------
need_libs() { # flag
	[[ -n ${_PKGS_LIB_LOADED:-} && -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_NT_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} ]] && return 0
	printf 'system: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}

scan_now() {
	scan_apply <<EOT
$(scan_job)
EOT
}

cli_verb() { # one of tool.conf's verbs= (act_cli, lib/tui.sh)
	local v=$1 a=${2:-}
	scan_now
	build_list
	case $v in
	hostname) do_host "$a" ;;
	timezone) do_zone "$a" ;;
	ntp-on) do_ntp on ;;
	ntp-off) do_ntp off ;;
	sysctl) do_sysctl "$a" "${3:-}" ;;
	sysctl-remove) do_unset "$a" ;;
	swap-on) do_swap "$a" on ;;
	swap-off) do_swap "$a" off ;;
	reboot | shutdown) do_power "$v" "${a:-now}" ;;
	cancel) do_power cancel ;;
	esac
}

tool_check() { # --check [NAME]… : lib/check.sh holds the contract
	local d
	need_libs --check || return 3
	ck_begin system "$@" || return "$CK_RC"
	scan_now
	case $F_ntp in
	yes) ck_add ok ntp "in sync" ;;
	no) ck_add warn ntp "the clock is not in sync" ;;
	*) ck_add unknown ntp "nothing here tells whether the clock is in sync" ;;
	esac
	if [[ -n $F_offset ]]; then
		if ((F_offset > SYS_NTP_MS)); then ck_add warn offset "the clock is $F_offset ms off"; else ck_add ok offset "$F_offset ms"; fi
	else ck_add na offset "no time service here tells its offset"; fi
	if [[ $F_reboot == 1 ]]; then
		if [[ $F_reboot_at =~ ^[0-9]+$ ]] && d=$(((NOW0 + SECONDS - F_reboot_at) / 86400)) && ((d < SYS_REBOOT_DAYS)); then
			ck_add ok reboot "needed for $d days (warns from $SYS_REBOOT_DAYS)"
		else ck_add warn reboot "a restart is needed${d:+ for $d days}"; fi
	elif [[ $F_reboot == 0 ]]; then
		ck_add ok reboot "no sign that one is needed"
	elif [[ -n $F_reboot_why ]]; then
		ck_add unknown reboot "$F_reboot_why"
	else ck_add na reboot "this system does not say whether one is needed"; fi
	if [[ -n $F_swap ]]; then
		if ((F_swap >= SYS_SWAP_CRIT)); then ck_add crit swap "$F_swap% in use"; elif ((F_swap >= SYS_SWAP_WARN)); then ck_add warn swap "$F_swap% in use"; else ck_add ok swap "$F_swap% in use"; fi
	elif [[ $OSK == linux && -n $F_avail ]]; then
		ck_add ok swap "no swap is on"
	else ck_add unknown swap "nothing here tells about swap"; fi
	case $F_temp in
	"") ck_add na temperature "no sensor here" ;;
	ok) ck_add ok temperature "no sensor is over its limit" ;;
	*) if [[ -n $F_temp_crit ]]; then ck_add crit temperature "$F_temp"; else ck_add warn temperature "$F_temp"; fi ;;
	esac
	if [[ -n $F_files ]]; then
		if ((F_files >= SYS_FILES_WARN)); then ck_add warn files "$F_files% of all file handles"; else ck_add ok files "$F_files% of all file handles"; fi
	fi
	ck_end
}

print_json() { # --list --json
	need_libs --json || return 1
	scan_now
	js_open system
	js_val hostname "$F_host" timezone "$F_zone" in_sync "$F_ntp" offset_ms# "$F_offset" restart_needed? "$F_reboot" swap_percent# "$F_swap"
	rw_json
	js_close
}

print_plain() {
	need_libs --list || return 1
	printf '\n  %s %s\n' "SYSTEM" "$TOOLBOX_VERSION"
	scan_now
	rw_plain
	printf '\n  %s\n\n' "Run ./cli.sh system in a terminal for the interactive UI."
}

usage() { # header lines 5-19 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 19)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	[[ -n ${_TUI_LIB_LOADED:-} ]] && cli_help
	return 0
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_PKGS_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} || -z ${_UN_LIB_LOADED:-} || -z ${_FILES_LIB_LOADED:-} || -z ${_ROWS_LIB_LOADED:-} || -z ${_NT_LIB_LOADED:-} ]]; then
		printf 'system: missing shared libraries in %s\n' "$SCRIPT_DIR/../../lib" >&2
		printf 'system: the TUI needs the toolbox root (lib/ two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="SYSTEM"
	TUI_DWG="SYS-026"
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
			act_cli system "$@"
			exit $?
		fi
		printf 'system: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
