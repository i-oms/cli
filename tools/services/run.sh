#!/usr/bin/env bash
# ============================================================================
#  SERVICES MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  systemd, OpenRC, launchd, SysV init and Windows services from one screen.
#  Sheets 01 services  02 failed  03 timers  04 boot (startup time)  05 sockets
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–5  a sheet
#         Enter  status + actions (start, stop, restart, reload, boot, logs)
#         t start/stop  R restart  A start at boot on/off  M mask  c clear failed
#         L logs  v view unit  e edit override  E edit the full unit
#         m limits  X hardening  V environment  H why it restarted  f log by time
#         W mark as must run  F recovery (Windows)  S system / user scope
#         D dependencies  T verify unit
#         i new service from a template  d remove a service you created
#         r refresh  / find  ? help  s settings  q quit (toolbox: q/b back, Q all)
#  Mouse  click row = select · click again = Enter · wheel = scroll
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    SERVICES_BACKEND=systemd|openrc|launchd|windows|sysv forces a backend
#         SERVICES_SCOPE=user starts in the user scope (systemd, launchd)
#  Needs  systemctl, rc-service, launchctl, sc.exe or service; sudo for system
#         services (Windows: an elevated Git Bash to change a service)
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Services Manager needs bash."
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
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"

# shellcheck source=../../lib/files.sh
[[ -r ${TUI_LIB%/*}/files.sh ]] && . "${TUI_LIB%/*}/files.sh"

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=5 # 0 services  1 failed  2 timers  3 boot  4 sockets and paths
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
TUI_NAME="Services Manager"
SUBTITLE="services, failures, timers, boot, sockets"
SHEET_FULL=(SERVICES FAILED TIMERS BOOT SOCKETS)
SHEET_ABBR=(SVC FAIL TIMR BOOT SOCK)
SHEET_COUNTED=(1 1 1 0 1)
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

BK=pending # pending | systemd | openrc | launchd | windows | sysv | none
BK_VER=""  # "systemd 252", "OpenRC 0.52", …
BK_NOTE="" # a problem worth showing (user manager unreachable, …)
ADMIN=0    # root (Unix) / elevated (Windows)
SCOPE=${SERVICES_SCOPE:-system}
[[ $SCOPE == user ]] || SCOPE=system
BOOT_TOTAL=""
LOADED=0
JOB="" # scan | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0 0)
RUNLEVEL=${RUNLEVEL:-default}
# SysV init scripts: Debian keeps /etc/init.d, Red Hat /etc/rc.d/init.d.
# SERVICES_INITD overrides the folder (fixtures and unusual hosts).
if [[ -z ${SERVICES_INITD:-} ]]; then
	if [[ -d /etc/init.d ]]; then SERVICES_INITD=/etc/init.d; else SERVICES_INITD=/etc/rc.d/init.d; fi
fi
# Copies of changed drop-ins and environment files (one folder per unit) and
# Windows SCM records saved before a delete (the binary stays on disk).
SVC_BACKUPS=${SVC_BACKUPS:-${SCRIPT_DIR}/backups}
MUST_FILE=${SERVICES_WATCH:-${SCRIPT_DIR}/watch.conf} # the services that must run
MUST=$'\n'

# Services (scan_apply): one entry per service / template
V_UNIT=() V_NAME=() V_KIND=() V_ACT=() V_SUB=() V_BOOT=() V_DESC=() V_PID=()
V_MEM=() V_CPU=() V_SINCE=() V_RST=() V_PATH=() V_DROP=() V_POL=() V_VEND=()
V_EXTRA=() V_RES=()
V_ORD=() FAIL_ORD=()
G_UNIT=() G_TEXT=()                                                                     # recent log lines of failed units
T_UNIT=() T_NAME=() T_ACT=() T_BOOT=() T_NEXT=() T_LAST=() T_TRIG=() T_CAL=() T_DESC=() # timers
A_TIME=() A_UNIT=() A_MS=()                                                             # boot blame
K_UNIT=() K_KIND=() K_ACT=() K_SUB=() K_BOOT=() K_WHAT=() K_RUNS=() K_CON=() K_ACC=() K_PATH=() K_DESC=() # sockets, paths
BOOT_PARTS=() BOOT_MS=0 BOOT_TOP="" MEM_TOP=""                                          # svc_summary, per scan
SUM_RUN=0 SUM_FAIL=0 SUM_STOP=0 SUM_MID=0

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# Units whose loss cuts the operator off or breaks the system: stop, restart,
# mask and disable ask first (DESIGN.md §6 "confirm before anything
# destructive").
CRITICAL=" dbus systemd-journald systemd-logind systemd-udevd systemd-networkd systemd-resolved NetworkManager networking network wpa_supplicant ssh sshd udev devfs localmount systemd-udevd-control systemd-udevd-kernel systemd-journald-dev-log "
# The same for Windows: RPC and the service host, logon, events, firewall, network, remote desktop.
CRITICAL+="RpcSs RpcEptMapper DcomLaunch LSM BrokerInfrastructure SystemEventsBroker CoreMessagingRegistrar PlugPlay Power SamSs Netlogon NTDS gpsvc ProfSvc UserManager CryptSvc KeyIso EventLog Winmgmt Schedule BFE mpssvc Dhcp Dnscache NlaSvc netprofm nsi WlanSvc dot3svc LanmanServer LanmanWorkstation TermService UmRdpService SessionEnv vmms vmcompute "

# --- Platform helpers (tool-local: --list runs without lib/tui.sh) ----------
svc_on_win() {
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

# Git Bash rewrites /s, /v and /q:… into paths: never for Windows commands.
wcmd() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }
wsc() { wcmd sc.exe "$@"; }

sd() { # systemctl in the current scope
	if [[ $SCOPE == user ]]; then systemctl --user "$@"; else systemctl "$@"; fi
}
sda() { # systemd-analyze in the current scope
	if [[ $SCOPE == user ]]; then systemd-analyze --user "$@"; else systemd-analyze "$@"; fi
}
jctl() { # journalctl in the current scope
	if [[ $SCOPE == user ]]; then journalctl --user "$@"; else journalctl "$@"; fi
}

detect_bk() { # -> BK (in the job)
	BK=none
	case ${SERVICES_BACKEND:-} in systemd | openrc | launchd | windows | sysv)
		BK=$SERVICES_BACKEND
		return 0
		;;
	esac
	if svc_on_win; then
		BK=windows
	elif command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
		BK=systemd
	elif command -v rc-service >/dev/null 2>&1; then
		BK=openrc
	elif command -v launchctl >/dev/null 2>&1; then
		BK=launchd
	elif command -v service >/dev/null 2>&1; then
		BK=sysv
	fi
	return 0
}

strip_wday() { # "Tue 2026-12-02 06:03:28 UTC" -> SW "2026-12-02 06:03:28 UTC"
	SW=$1
	case $SW in [A-Z][a-z][a-z]" "*) SW=${SW#* } ;; esac
	case $SW in "" | n/a | "[not set]") SW="" ;; esac
}

# --- Scan (background; prints |-separated lines for scan_apply) ---------------
# B|backend|scope|version|admin|note
# V|unit|name|kind|active|sub|boot|desc|pid|memKB|cpuNs|since|restarts|path|dropins|policy|vendor|extra|result
# G|unit|log line      M|unit|name|active|boot|next|last|triggers|schedule|desc
# Z|boot total|parts   A|time|unit       E|none|message
# K|unit|socket or path|active|sub|boot|listens on or watches|starts|open|accepted|file|desc
SD_PROPS=Id,Description,LoadState,ActiveState,SubState,UnitFileState,MainPID,MemoryCurrent,CPUUsageNSec,ActiveEnterTimestamp,NRestarts,FragmentPath,DropInPaths,Restart,Result,ExecMainStatus

scan_job() {
	prog_total 2
	detect_bk
	prog_step
	case $BK in
	systemd) sd_scan ;;
	openrc) op_scan ;;
	launchd) ld_scan ;;
	windows) w_scan ;;
	sysv) sv_scan ;;
	*) printf 'E|none|no service manager found (systemctl, rc-service, launchctl, sc.exe or service)\n' ;;
	esac
	prog_step
	return 0
}

sd_scan() {
	local u st v ver admin=0 out note="" i n t
	local seen=" " fl=" "
	local -a names=() tpls=() tst=() failed=() tnames=()
	((${EUID:-1} == 0)) && admin=1
	ver=$(systemctl --version 2>/dev/null)
	ver=${ver%%$'\n'*}
	ver=${ver%% (*}
	while read -r u st _; do
		case $u in
		*@.service)
			tpls+=("$u")
			tst+=("$st")
			;;
		*.service)
			names+=("$u")
			seen+="$u "
			;;
		esac
	done < <(sd list-unit-files --type=service --no-legend --no-pager 2>/dev/null)
	while read -r u _; do
		[[ $u == *.service ]] || continue
		case $seen in *" $u "*) continue ;; esac
		names+=("$u")
		seen+="$u "
	done < <(sd list-units --type=service --all --no-legend --no-pager --plain 2>/dev/null)
	if ((${#names[@]} == 0 && ${#tpls[@]} == 0)); then
		note="no units listed"
		[[ $SCOPE == user ]] && note="the user service manager is not reachable (no login session?)"
	fi
	printf 'B|systemd|%s|%s|%s|%s\n' "$SCOPE" "$ver" "$admin" "$note"
	if ((${#names[@]})); then
		out=$(sd show -p "$SD_PROPS" -- "${names[@]}" 2>/dev/null)
		sd_emit <<<"$out"
	fi
	# Templates (foo@.service): one row each, with their running instances.
	for ((i = 0; i < ${#tpls[@]}; i++)); do
		t=${tpls[$i]}
		local pre=${t%.service} inst="" p=""
		for n in ${names[@]+"${names[@]}"}; do
			case $n in "$pre"?*.service)
				v=${n#"$pre"}
				inst+="${v%.service} "
				;;
			esac
		done
		for p in /etc/systemd/system /usr/lib/systemd/system /lib/systemd/system \
			"$HOME/.config/systemd/user" /usr/lib/systemd/user; do
			[[ -f $p/$t ]] && break
			p=""
		done
		[[ -n $p ]] && p="$p/$t"
		v=1
		[[ $p == /etc/* || $p == "$HOME"/* ]] && v=0
		printf 'V|%s|%s|tpl|||%s|template unit||||||%s||%s|%s|%s|\n' "$t" "${pre}" "${tst[$i]}" "$p" "" "$v" "${inst% }"
	done
	# Recent journal lines of failed units (at most 10 units, 6 lines each).
	n=0
	for u in ${SD_FAILED[@]+"${SD_FAILED[@]}"}; do
		((n++ >= 10)) && break
		while IFS= read -r v; do
			[[ -n $v ]] && printf 'G|%s|%s\n' "$u" "${v//|/!}"
		done < <(jctl -u "$u" -n 6 --no-pager -q -o short 2>/dev/null)
	done
	# Timers.
	seen=" "
	while read -r u _; do
		[[ $u == *.timer ]] || continue
		case $seen in *" $u "*) continue ;; esac
		tnames+=("$u")
		seen+="$u "
	done < <(
		sd list-unit-files --type=timer --no-legend --no-pager 2>/dev/null
		sd list-units --type=timer --all --no-legend --no-pager --plain 2>/dev/null
	)
	if ((${#tnames[@]})); then
		out=$(sd show -p Id,Description,ActiveState,UnitFileState,NextElapseUSecRealtime,LastTriggerUSec,Triggers,TimersCalendar,TimersMonotonic -- "${tnames[@]}" 2>/dev/null)
		tm_emit <<<"$out"
	fi
	# Socket and path units: what they wait for and what they start.
	tnames=() seen=" "
	while read -r u _; do
		case $u in *@.* | [!A-Za-z0-9_-]*) continue ;; *.socket | *.path) ;; *) continue ;; esac
		case $seen in *" $u "*) continue ;; esac
		tnames+=("$u")
		seen+="$u "
	done < <(
		sd list-unit-files --type=socket,path --no-legend --no-pager 2>/dev/null
		sd list-units --type=socket,path --all --no-legend --no-pager --plain 2>/dev/null
	)
	if ((${#tnames[@]})); then
		sk_emit < <(sd show -p Id,Description,LoadState,ActiveState,SubState,UnitFileState,FragmentPath,Triggers,Listen,Paths,NConnections,NAccepted -- "${tnames[@]}" 2>/dev/null)
	fi
	# Boot timing (fails in containers and without systemd-analyze: no rows).
	if command -v systemd-analyze >/dev/null 2>&1; then
		v=$(sda time 2>/dev/null)
		v=${v%%$'\n'*}
		[[ $v == *"= "* ]] && printf 'Z|%s|%s\n' "${v##*= }" "${v%% = *}"
		n=0
		while IFS= read -r v; do
			v=${v#"${v%%[![:space:]]*}"}
			[[ -n $v ]] || continue
			u=${v##* }
			t=${v% *}
			printf 'A|%s|%s\n' "$t" "$u"
			((++n >= 40)) && break
		done < <(sda blame --no-pager 2>/dev/null)
	fi
	return 0
}

SD_FAILED=()
SD_SEEN=" "
sd_emit() { # stdin: systemctl show blocks -> V lines (and SD_FAILED)
	local line k v id="" desc="" load="" act="" sub="" ufs="" pid="" mem="" cpu="" since="" nr="" path="" drop="" pol="" res="" ems=""
	SD_FAILED=()
	SD_SEEN=" "
	while IFS= read -r line || [[ -n $line ]]; do
		if [[ -z $line ]]; then
			[[ -n $id ]] && sd_line
			id="" desc="" load="" act="" sub="" ufs="" pid="" mem="" cpu="" since="" nr="" path="" drop="" pol="" res="" ems=""
			continue
		fi
		k=${line%%=*}
		v=${line#*=}
		case $k in
		Id) id=$v ;;
		Description) desc=$v ;;
		LoadState) load=$v ;;
		ActiveState) act=$v ;;
		SubState) sub=$v ;;
		UnitFileState) ufs=$v ;;
		MainPID) pid=$v ;;
		MemoryCurrent) mem=$v ;;
		CPUUsageNSec) cpu=$v ;;
		ActiveEnterTimestamp) since=$v ;;
		NRestarts) nr=$v ;;
		FragmentPath) path=$v ;;
		DropInPaths) drop=$v ;;
		Restart) pol=$v ;;
		Result) res=$v ;;
		ExecMainStatus) ems=$v ;;
		esac
	done
	[[ -n $id ]] && sd_line
	return 0
}

sd_line() { # the locals of sd_emit -> one V line
	local kb="" vend=1 nm
	[[ $load == not-found ]] && return 0
	# Aliases (dbus-org.freedesktop.hostname1 -> systemd-hostnamed) resolve
	# to the same Id: list each unit once.
	case $SD_SEEN in *" $id "*) return 0 ;; esac
	SD_SEEN+="$id "
	[[ $load == masked ]] && ufs=masked
	[[ $mem =~ ^[0-9]{1,15}$ ]] && kb=$((mem / 1024))
	[[ $cpu =~ ^[0-9]{1,18}$ ]] || cpu=""
	[[ $pid == 0 ]] && pid=""
	strip_wday "$since"
	since=$SW
	[[ $path == /etc/* || $path == "$HOME"/* || $path == /run/* ]] && vend=0
	[[ -z $path ]] && vend=1
	drop=${drop// /;}
	nm=${id%.service}
	[[ $act == failed ]] && SD_FAILED+=("$id")
	[[ $res == success ]] && res=""
	[[ -n $res && -n $ems && $ems != 0 ]] && res="$res (status $ems)"
	printf 'V|%s|%s|svc|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s||%s\n' "$id" "$nm" "$act" "$sub" "${ufs:--}" \
		"${desc//|/!}" "$pid" "$kb" "$cpu" "$since" "$nr" "$path" "${drop//|/!}" "$pol" "$vend" "${res//|/!}"
}

tm_emit() { # stdin: systemctl show blocks of timers -> M lines
	local line k v id="" desc="" act="" ufs="" next="" last="" trig="" cal="" mono=""
	while IFS= read -r line || [[ -n $line ]]; do
		if [[ -z $line ]]; then
			[[ -n $id ]] && tm_line
			id="" desc="" act="" ufs="" next="" last="" trig="" cal="" mono=""
			continue
		fi
		k=${line%%=*}
		v=${line#*=}
		case $k in
		Id) id=$v ;;
		Description) desc=$v ;;
		ActiveState) act=$v ;;
		UnitFileState) ufs=$v ;;
		NextElapseUSecRealtime) next=$v ;;
		LastTriggerUSec) last=$v ;;
		Triggers) trig=$v ;;
		TimersCalendar) cal=$v ;;
		TimersMonotonic) mono=$v ;;
		esac
	done
	[[ -n $id ]] && tm_line
	return 0
}

tm_line() {
	local sch=""
	if [[ $cal == *OnCalendar=* ]]; then
		sch=${cal#*OnCalendar=}
		sch=${sch%% ;*}
	elif [[ -n $mono ]]; then
		sch=${mono#\{ }
		sch=${sch%% ;*}
	fi
	strip_wday "$next"
	next=$SW
	strip_wday "$last"
	last=$SW
	printf 'M|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$id" "${id%.timer}" "$act" "${ufs:--}" "$next" "$last" \
		"${trig//|/!}" "${sch//|/!}" "${desc//|/!}"
}

sk_emit() { # stdin: systemctl show blocks of sockets and paths -> K lines
	local line k v id="" desc="" load="" act="" sub="" ufs="" path="" trig="" what="" con="" acc="" seen=" "
	while IFS= read -r line || [[ -n $line ]]; do
		if [[ -z $line ]]; then
			sk_line
			id="" desc="" load="" act="" sub="" ufs="" path="" trig="" what="" con="" acc=""
			continue
		fi
		k=${line%%=*}
		v=${line#*=}
		case $k in
		Id) id=$v ;;
		Description) desc=$v ;;
		LoadState) load=$v ;;
		ActiveState) act=$v ;;
		SubState) sub=$v ;;
		UnitFileState) ufs=$v ;;
		FragmentPath) path=$v ;;
		Triggers) trig=$v ;;
		Listen | Paths) [[ -n $v ]] && what+="${what:+; }$v" ;;
		NConnections) con=$v ;;
		NAccepted) acc=$v ;;
		esac
	done
	sk_line
}
sk_line() { # the locals of sk_emit
	[[ -n $id && $load != not-found && $seen != *" $id "* ]] || return 0
	seen+="$id "
	[[ $load == masked ]] && ufs=masked
	printf 'K|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$id" "${id##*.}" "$act" "$sub" "${ufs:--}" \
		"${what//|/!}" "$trig" "$con" "$acc" "$path" "${desc//|/!}"
}

op_scan() {
	local ver admin=0 rcs rlv line n st rest lv desc pid f cmd owned=" " act sub boot since nr vend
	((${EUID:-1} == 0)) && admin=1
	ver=$(openrc --version 2>/dev/null)
	ver=${ver%%$'\n'*}
	ver="OpenRC ${ver##* }"
	printf 'B|openrc|system|%s|%s|\n' "$ver" "$admin"
	# State per service: rc-status lines " name   [  started 00:01:02 (0) ]".
	local stl=" " lvl=" "
	while IFS= read -r line; do
		[[ $line == *"["*"]"* ]] || continue
		n=${line#"${line%%[![:space:]]*}"}
		n=${n%%[[:space:]]*}
		rest=${line#*[}
		rest=${rest%]*}
		rest=${rest#"${rest%%[![:space:]]*}"}
		rest=${rest%"${rest##*[![:space:]]}"}
		stl+="$n=${rest// /_} "
	done < <(rc-status -a -C 2>/dev/null)
	# Runlevels per service: rc-update show -v lines "  name | default boot".
	while IFS= read -r line; do
		[[ $line == *"|"* ]] || continue
		n=${line%%|*}
		n=${n//[[:space:]]/}
		lv=${line#*|}
		lv=${lv#"${lv%%[![:space:]]*}"}
		lv=${lv%"${lv##*[![:space:]]}"}
		[[ -n $lv ]] && lvl+="$n=${lv// /,} "
	done < <(rc-update show -v 2>/dev/null)
	# Init scripts a package owns (Alpine's apk database): vendor, not removable.
	if [[ -r /lib/apk/db/installed ]]; then
		local indir=0
		while IFS= read -r line; do
			case $line in
			F:etc/init.d) indir=1 ;;
			F:*) indir=0 ;;
			R:*) ((indir)) && owned+="${line#R:} " ;;
			esac
		done </lib/apk/db/installed
	fi
	while IFS= read -r n; do
		[[ -n $n ]] || continue
		st=unknown since="" nr=""
		case $stl in *" $n="*)
			st=${stl#*" $n="}
			st=${st%% *}
			;;
		esac
		rest=${st#*_}
		[[ $rest == "$st" ]] && rest=""
		st=${st%%_*}
		if [[ $rest == *"("*")"* ]]; then
			nr=${rest#*(}
			nr=${nr%)*}
			rest=${rest%%_(*}
		fi
		since=${rest//_/ }
		case $st in
		started) act=active sub=running ;;
		crashed) act=failed sub=crashed ;;
		starting) act=activating sub=starting ;;
		stopping) act=deactivating sub=stopping ;;
		inactive) act=inactive sub=inactive ;;
		*) act=inactive sub=stopped ;;
		esac
		boot=disabled lv=""
		case $lvl in *" $n="*)
			lv=${lvl#*" $n="}
			lv=${lv%% *}
			boot=enabled
			;;
		esac
		desc="" cmd=""
		f=/etc/init.d/$n
		if [[ -r $f ]]; then
			while IFS= read -r line; do
				case $line in
				description=*)
					desc=${line#description=}
					desc=${desc#[\"\']}
					desc=${desc%[\"\']}
					;;
				command=*)
					cmd=${line#command=}
					cmd=${cmd#[\"\']}
					cmd=${cmd%[\"\']}
					;;
				esac
			done <"$f"
		fi
		pid=""
		for p in "/run/supervise-$n.pid" "/run/$n.pid" "/run/$n/$n.pid" "/var/run/$n.pid"; do
			[[ -r $p ]] && { read -r pid <"$p" || true; } && break
		done
		[[ $pid =~ ^[0-9]+$ ]] || pid=""
		vend=0
		case $owned in *" $n "*) vend=1 ;; esac
		local drop=""
		[[ -f /etc/conf.d/$n ]] && drop=/etc/conf.d/$n
		printf 'V|%s|%s|svc|%s|%s|%s|%s|%s|||%s|%s|%s|%s||%s|%s|\n' "$n" "$n" "$act" "$sub" "$boot" \
			"${desc//|/!}" "$pid" "$since" "$nr" "$f" "$drop" "$vend" "${lv//,/ }${cmd:+ · $cmd}"
	done < <(rc-service --list 2>/dev/null | sort)
	return 0
}

ld_scan() {
	local dom out line pid code label f p dis=" " seen=" " admin=0 ver
	local -a dirs=()
	((${EUID:-1} == 0)) && admin=1
	ver=$(sw_vers -productVersion 2>/dev/null)
	if [[ $SCOPE == user ]]; then
		dom="gui/${UID:-501}"
		dirs=("$HOME/Library/LaunchAgents" /Library/LaunchAgents)
		out=$(launchctl list 2>/dev/null)
	else
		dom=system
		dirs=(/Library/LaunchDaemons)
		# The system domain's services block: "  pid  status  label".
		out=$(launchctl print system 2>/dev/null | sed -n '/^[[:space:]]*services = {/,/^[[:space:]]*}/p')
	fi
	printf 'B|launchd|%s|launchd%s|%s|\n' "$SCOPE" "${ver:+ (macOS $ver)}" "$admin"
	while IFS= read -r line; do
		case $line in *'" => disabled'* | *'" => true'*)
			label=${line#*\"}
			label=${label%%\"*}
			dis+="$label "
			;;
		esac
	done < <(launchctl print-disabled "$dom" 2>/dev/null)
	ld_row() { # pid code label
		local act sub boot=enabled plist="" vend=1 d p=${1//[!0-9]/}
		[[ $p == 0 ]] && p=""
		for d in "${dirs[@]}"; do
			[[ -f $d/$3.plist ]] && plist=$d/$3.plist && break
		done
		[[ $plist == "$HOME"/* ]] && vend=0
		[[ $3 == com.apple.* ]] && vend=1
		case $dis in *" $3 "*) boot=disabled ;; esac
		if [[ $1 =~ ^[0-9]+$ && $1 != 0 ]]; then
			act=active sub=running
		elif [[ $1 == unloaded ]]; then
			act=inactive sub=unloaded
		elif [[ -n $2 && $2 != 0 && $2 != - ]]; then
			act=failed sub="exit $2"
		else
			act=inactive sub=stopped
		fi
		printf 'V|%s|%s|svc|%s|%s|%s|%s|%s|||||%s|||%s|%s|\n' "$3" "$3" "$act" "$sub" "$boot" "$3" \
			"$p" "$plist" "$vend" "$dom"
	}
	while IFS= read -r line; do
		line=${line#"${line%%[![:space:]]*}"}
		[[ -n $line && $line != PID* && $line != *"services = {"* && $line != "}" ]] || continue
		pid=${line%%[[:space:]]*}
		line=${line#*[[:space:]]}
		line=${line#"${line%%[![:space:]]*}"}
		code=${line%%[[:space:]]*}
		label=${line##*[[:space:]]}
		[[ -n $label ]] || continue
		seen+="$label "
		ld_row "$pid" "$code" "$label"
	done <<<"$out"
	[[ $SCOPE == user ]] && ld_brew
	for p in "${dirs[@]}"; do
		for f in "$p"/*.plist; do
			[[ -f $f ]] || continue
			label=${f##*/}
			label=${label%.plist}
			case $seen in *" $label "*) ;; *) ld_row unloaded "" "$label" ;; esac
			# Interval jobs count as timers.
			local sch="" l2 nexti=0
			while IFS= read -r l2; do
				case $l2 in
				*"<key>StartCalendarInterval</key>"*) sch=calendar ;;
				*"<key>StartInterval</key>"*) nexti=1 ;;
				*"<integer>"*)
					if ((nexti)); then
						sch=${l2#*<integer>}
						sch="every ${sch%%<*}s"
						nexti=0
					fi
					;;
				esac
			done <"$f"
			if [[ -n $sch ]]; then
				local tact=inactive tboot=enabled
				case $seen in *" $label "*) tact=active ;; esac
				case $dis in *" $label "*) tboot=disabled ;; esac
				printf 'M|%s|%s|%s|%s|||%s|%s|%s\n' "$label" "$label" "$tact" "$tboot" "$label" "$sch" "$f"
			fi
		done
	done
	return 0
}

ld_brew() { # Homebrew formulas with a service that launchd does not know yet (ld_scan's locals)
	local name st file
	command -v brew >/dev/null 2>&1 || return 0
	while read -r name st _; do
		[[ -n $name && $name != Name && $name =~ ^[A-Za-z0-9][A-Za-z0-9@+._-]*$ ]] || continue
		label=homebrew.mxcl.$name
		case $seen in *" $label "*) continue ;; esac
		[[ -f $HOME/Library/LaunchAgents/$label.plist ]] && continue # listed below, as not loaded
		seen+="$label "
		file=inactive
		[[ $st == error ]] && file=failed
		printf 'V|%s|%s|svc|%s|%s|disabled|Homebrew formula %s|||||||||1|%s|\n' "$label" "$label" "$file" "not started" "$name" "$dom"
	done < <(HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ENV_HINTS=1 brew services list 2>/dev/null)
}

w_scan() {
	local q reg dly img line name="" disp="" st="" code="" pid="" act sub boot vend admin=0 v res
	# Five Windows commands at ~1.5 s each: run them side by side.
	local tdir key='HKLM\SYSTEM\CurrentControlSet\Services'
	tdir=$(mktemp -d "${TMPDIR:-/tmp}/svc.XXXXXX" 2>/dev/null) || tdir=""
	if [[ -n $tdir ]]; then
		wsc queryex type= service state= all >"$tdir/q" 2>/dev/null &
		wcmd reg.exe query "$key" /s /v Start >"$tdir/s" 2>/dev/null &
		wcmd reg.exe query "$key" /s /v DelayedAutostart >"$tdir/d" 2>/dev/null &
		wcmd reg.exe query "$key" /s /v ImagePath >"$tdir/i" 2>/dev/null &
		(wcmd net.exe session >/dev/null 2>&1 && : >"$tdir/admin") &
		wait
		q=$(<"$tdir/q") reg=$(<"$tdir/s") dly=$(<"$tdir/d") img=$(<"$tdir/i")
		[[ -e $tdir/admin ]] && admin=1
		rm -rf -- "$tdir"
	else
		q=$(wsc queryex type= service state= all 2>/dev/null)
		reg=$(wcmd reg.exe query "$key" /s /v Start 2>/dev/null)
		dly=$(wcmd reg.exe query "$key" /s /v DelayedAutostart 2>/dev/null)
		img=$(wcmd reg.exe query "$key" /s /v ImagePath 2>/dev/null)
		wcmd net.exe session >/dev/null 2>&1 && admin=1
	fi
	printf 'B|windows|system|Windows SCM|%s|\n' "$admin"
	# Registry output -> one variable per service, ${prefix}${name with
	# non-word characters as _}, read back with ${!var}: O(1) lookups that
	# work on bash 3.2 (no associative arrays). This job runs in its own
	# process, so the variables never reach the UI.
	reg_index() { # prefix text
		local l k="" val
		while IFS= read -r l; do
			l=${l%$'\r'}
			case $l in
			HKEY_LOCAL_MACHINE\\*)
				k=${l##*\\}
				k=${k//[!A-Za-z0-9_]/_}
				;;
			*REG_DWORD*)
				val=${l##*0x}
				printf -v "$1$k" '%s' "$((16#${val:-0}))"
				;;
			*REG_EXPAND_SZ* | *REG_SZ*)
				val=${l#*REG_EXPAND_SZ}
				[[ $val == "$l" ]] && val=${l#*REG_SZ}
				val=${val#"${val%%[![:space:]]*}"}
				printf -v "$1$k" '%s' "${val//|/!}"
				;;
			esac
		done <<<"$2"
	}
	reg_index WS_ "$reg"
	reg_index WD_ "$dly"
	reg_index WI_ "$img"
	w_get() { # prefix name -> WG
		local v="$1${2//[!A-Za-z0-9_]/_}"
		WG=${!v:-}
	}
	w_emit() {
		[[ -n $name ]] || return 0
		case $st in
		RUNNING) act=active sub=running ;;
		STOPPED) act=inactive sub=stopped ;;
		START_PENDING) act=activating sub=starting ;;
		STOP_PENDING) act=deactivating sub=stopping ;;
		PAUSED) act=active sub=paused ;;
		*) act=inactive sub=${st:-unknown} ;;
		esac
		w_get WS_ "$name"
		case $WG in
		0) boot=boot ;;
		1) boot=system ;;
		2)
			boot=auto
			w_get WD_ "$name"
			[[ $WG == 1 ]] && boot=delayed
			;;
		3) boot=manual ;;
		4) boot=disabled ;;
		*) boot=- ;;
		esac
		# An automatic service that stopped with an error code has failed.
		if [[ $st == STOPPED && ($boot == auto || $boot == delayed) && -n $code && $code != 0 && $code != 1077 ]]; then
			act=failed sub="exit $code"
		fi
		w_get WI_ "$name"
		vend=1
		res=""
		[[ -n $code && $code != 0 && $code != 1077 ]] && res="exit code $code"
		[[ $pid == 0 ]] && pid=""
		printf 'V|%s|%s|svc|%s|%s|%s|%s|%s||||||||%s|%s|%s\n' "$name" "$name" "$act" "$sub" "$boot" \
			"${disp//|/!}" "$pid" "$vend" "$WG" "$res"
	}
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in
		SERVICE_NAME:*)
			w_emit
			name=${line#SERVICE_NAME: }
			disp="" st="" code="" pid=""
			;;
		DISPLAY_NAME:*) disp=${line#DISPLAY_NAME: } ;;
		*STATE*:*)
			v=${line#*: }
			v=${v#* }
			v=${v#"${v%%[![:space:]]*}"}
			st=${v%%[[:space:]]*}
			;;
		*WIN32_EXIT_CODE*:*)
			v=${line#*: }
			code=${v%%[[:space:]]*}
			;;
		*PID*:*)
			v=${line#*: }
			pid=${v%%[[:space:]]*}
			;;
		esac
	done <<<"$q"
	w_emit
	return 0
}

sv_boot_state() { # name -> SVB (enabled | disabled | -), fork-free symlink check
	local d p
	SVB=-
	for d in /etc/rc2.d /etc/rc3.d /etc/rc4.d /etc/rc5.d /etc/rc.d/rc2.d /etc/rc.d/rc3.d /etc/rc.d/rc4.d /etc/rc.d/rc5.d; do
		for p in "$d"/S[0-9][0-9]"$1"; do
			# -L too: a link left by a package whose script is gone still
			# says "enabled", so boot state stays truthful.
			[[ -e $p || -L $p ]] && {
				SVB=enabled
				return 0
			}
		done
	done
	for d in /etc/rc2.d /etc/rc3.d /etc/rc4.d /etc/rc5.d /etc/rc.d/rc2.d /etc/rc.d/rc3.d /etc/rc.d/rc4.d /etc/rc.d/rc5.d; do
		for p in "$d"/K[0-9][0-9]"$1"; do
			[[ -e $p || -L $p ]] && {
				SVB=disabled
				return 0
			}
		done
	done
	return 0
}

sv_marker() { printf 'CLI Toolbox services (sysv)'; }

shq() { # string -> a single-quoted word for a generated /bin/sh script
	local s=$1
	s=${s//\'/\'\"\'\"\'}
	printf "'%s'" "$s"
}

sv_boot_argv() { # name on|off -> SVB_ARGV, the command that changes boot
	# This must be a list of external commands, never a shell function: the
	# caller runs it through as_root (sudo cannot execute a function).
	# update-rc.d (Debian) and chkconfig (RHEL, SUSE) first; rcN.d symlinks
	# are the portable fallback, so this works on a minimal host too.
	local n=$1 want=$2 d
	SVB_ARGV=()
	if command -v update-rc.d >/dev/null 2>&1; then
		if [[ $want == on ]]; then SVB_ARGV=(update-rc.d "$n" defaults); else SVB_ARGV=(update-rc.d "$n" disable); fi
		return 0
	fi
	if command -v chkconfig >/dev/null 2>&1; then
		SVB_ARGV=(chkconfig "$n" "$want")
		return 0
	fi
	if [[ $want == on ]]; then
		SVB_ARGV=(sh -c 'for d in /etc/rc2.d /etc/rc.d/rc2.d /etc/rc3.d /etc/rc.d/rc3.d /etc/rc4.d /etc/rc.d/rc4.d /etc/rc5.d /etc/rc.d/rc5.d /etc/rc0.d /etc/rc.d/rc0.d /etc/rc1.d /etc/rc.d/rc1.d /etc/rc6.d /etc/rc.d/rc6.d; do [ -d "$d" ] || continue; case ${d##*/} in rc2.d|rc3.d|rc4.d|rc5.d) ln -sf ../init.d/"$1" "$d/S20$1" ;; *) ln -sf ../init.d/"$1" "$d/K20$1" ;; esac; done; exit 0' sh "$n")
	else
		SVB_ARGV=(sh -c 'for d in /etc/rc0.d /etc/rc.d/rc0.d /etc/rc1.d /etc/rc.d/rc1.d /etc/rc2.d /etc/rc.d/rc2.d /etc/rc3.d /etc/rc.d/rc3.d /etc/rc4.d /etc/rc.d/rc4.d /etc/rc5.d /etc/rc.d/rc5.d /etc/rc6.d /etc/rc.d/rc6.d; do [ -d "$d" ] && rm -f "$d"/[SK][0-9][0-9]"$1"; done; exit 0' sh "$n")
	fi
	return 0
}

sv_scan() {
	local line n act sub boot vend path admin=0 marked=" " st bt=" " en key f v svar sdir
	((${EUID:-1} == 0)) && admin=1
	printf 'B|sysv|system|SysV service|%s|\n' "$admin"
	# Every init script becomes a row, even when its status command prints
	# nothing in the format below.
	sdir=$SERVICES_INITD
	# Only scripts this tool wrote carry its marker: those may be removed.
	# Anything else belongs to the admin or a package.
	while IFS= read -r line; do
		[[ -n $line ]] && marked+="${line##*/} "
	done < <(grep -lF "$(sv_marker)" "$sdir"/* 2>/dev/null)
	# chkconfig: "name 0:off 1:off 2:on …" or the xinetd "name on" form. A
	# name that is off in every runlevel is disabled, not unknown.
	while IFS= read -r line; do
		line=${line%$'\r'}
		line=${line#"${line%%[![:space:]]*}"}
		[[ -n $line ]] || continue
		n=${line%%[[:space:]]*}
		n=${n%:}
		[[ -n $n ]] || continue
		en=off
		case $line in
		*" 2:on"* | *" 3:on"* | *" 4:on"* | *" 5:on"*) en=on ;;
		*[[:space:]]on) en=on ;;
		esac
		bt+="$n=$en "
	done < <(chkconfig --list 2>/dev/null)
	# service --status-all prints " [ + ]  name" on sysvinit hosts; keep the
	# state per name in a variable (bash 3.2 has no associative arrays).
	while IFS= read -r line; do
		line=${line%$'\r'}
		[[ $line == *"["*"]"* ]] || continue
		st=${line#*[}
		st=${st%%]*}
		st=${st//[[:space:]]/}
		n=${line##*]}
		n=${n//[[:space:]]/}
		[[ -n $n ]] || continue
		case $st in
		+) v="active|running" ;;
		-) v="inactive|stopped" ;;
		*) v="inactive|unknown" ;;
		esac
		printf -v "SV_ST_${n//[^A-Za-z0-9_]/_}" '%s' "$v"
	done < <(service --status-all 2>&1)
	for f in "$sdir"/*; do
		[[ -f $f ]] || continue
		n=${f##*/}
		key=${n//[^A-Za-z0-9_]/_}
		svar=SV_ST_$key
		v=""
		eval "v=\${$svar-}"
		if [[ -n $v ]]; then
			act=${v%%|*}
			sub=${v#*|}
		else
			act=inactive sub=unknown
		fi
		boot=-
		case $bt in
		*" $n=on "*) boot=enabled ;;
		*" $n=off "*) boot=disabled ;;
		esac
		if [[ $boot == - ]]; then
			sv_boot_state "$n"
			boot=$SVB
		fi
		vend=1
		case $marked in *" $n "*) vend=0 ;; esac
		printf 'V|%s|%s|svc|%s|%s|%s|%s||||||%s|||%s||\n' "$n" "$n" "$act" "$sub" "$boot" "$n" "$f" "$vend"
	done
	return 0
}

# --- Applying the scan (fork-free) ----------------------------------------------
dur_ms() { # "1min 2.345s" / "345ms" -> DM (milliseconds)
	local w n u ip fp
	DM=0
	for w in $1; do
		n=${w%%[!0-9.]*}
		u=${w#"$n"}
		ip=${n%%.*}
		ip=${ip:-0}
		fp=0
		if [[ $n == *.* ]]; then
			fp=${n#*.}000
			fp=${fp:0:3}
		fi
		case $u in
		ms) DM=$((DM + 10#$ip)) ;;
		s) DM=$((DM + 10#$ip * 1000 + 10#$fp)) ;;
		min) DM=$((DM + 10#$ip * 60000 + 10#$fp * 60)) ;;
		h) DM=$((DM + 10#$ip * 3600000)) ;;
		esac
	done
}

scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l m n o p q r got=0 x
	V_UNIT=() V_NAME=() V_KIND=() V_ACT=() V_SUB=() V_BOOT=() V_DESC=() V_PID=()
	V_MEM=() V_CPU=() V_SINCE=() V_RST=() V_PATH=() V_DROP=() V_POL=() V_VEND=()
	V_EXTRA=() V_RES=() V_ORD=() FAIL_ORD=()
	G_UNIT=() G_TEXT=()
	T_UNIT=() T_NAME=() T_ACT=() T_BOOT=() T_NEXT=() T_LAST=() T_TRIG=() T_CAL=() T_DESC=()
	A_TIME=() A_UNIT=() A_MS=()
	K_UNIT=() K_KIND=() K_ACT=() K_SUB=() K_BOOT=() K_WHAT=() K_RUNS=() K_CON=() K_ACC=() K_PATH=() K_DESC=()
	BOOT_TOTAL="" BK_NOTE="" BOOT_PARTS=()
	while IFS='|' read -r tag a b c d e f g h i j k l m n o p q r; do
		case $tag in
		E)
			BK=none BK_NOTE=$b got=1
			;;
		B)
			BK=$a SCOPE=$b BK_VER=$c ADMIN=${d:-0} BK_NOTE=$e got=1
			;;
		V)
			V_UNIT+=("$a")
			V_NAME+=("$b")
			V_KIND+=("$c")
			V_ACT+=("$d")
			V_SUB+=("$e")
			V_BOOT+=("$f")
			V_DESC+=("$g")
			V_PID+=("$h")
			V_MEM+=("$i")
			V_CPU+=("$j")
			V_SINCE+=("$k")
			V_RST+=("$l")
			V_PATH+=("$m")
			V_DROP+=("$n")
			V_POL+=("$o")
			V_VEND+=("${p:-1}")
			V_EXTRA+=("$q")
			V_RES+=("$r")
			;;
		G)
			G_UNIT+=("$a")
			G_TEXT+=("$b")
			;;
		M)
			T_UNIT+=("$a")
			T_NAME+=("$b")
			T_ACT+=("$c")
			T_BOOT+=("$d")
			T_NEXT+=("$e")
			T_LAST+=("$f")
			T_TRIG+=("$g")
			T_CAL+=("$h")
			T_DESC+=("$i")
			;;
		K)
			K_UNIT+=("$a")
			K_KIND+=("$b")
			K_ACT+=("$c")
			K_SUB+=("$d")
			K_BOOT+=("$e")
			K_WHAT+=("$f")
			K_RUNS+=("$g")
			K_CON+=("$h")
			K_ACC+=("$i")
			K_PATH+=("$j")
			K_DESC+=("$k")
			;;
		Z)
			BOOT_TOTAL=$a
			svc_boot_parts "$b"
			;;
		A)
			A_TIME+=("$a")
			A_UNIT+=("$b")
			dur_ms "$a"
			A_MS+=("$DM")
			;;
		esac
	done
	((got)) || return 1
	# A marked service that is gone stays visible, so that it is missed (and W can unmark it).
	must_load
	if ((${#V_UNIT[@]})) && [[ $MUST != $'\n' ]]; then
		while IFS='|' read -r a b; do
			[[ $a == "$SCOPE" ]] || continue
			for ((x = 0; x < ${#V_UNIT[@]}; x++)); do [[ ${V_UNIT[x]} == "$b" ]] && continue 2; done
			V_UNIT+=("$b") V_NAME+=("${b%.service}") V_KIND+=(svc) V_ACT+=(missing) V_SUB+=("")
			V_BOOT+=(-) V_DESC+=("marked as must run, but there is no such service") V_PID+=("") V_MEM+=("") V_CPU+=("")
			V_SINCE+=("") V_RST+=("") V_PATH+=("") V_DROP+=("") V_POL+=("") V_VEND+=(1) V_EXTRA+=("") V_RES+=("")
		done <<<"$MUST"
	fi
	# Order: failed or missed, then running, then the rest (each in scan order = by name).
	local pass
	for pass in 0 1 2; do
		for ((x = 0; x < ${#V_UNIT[@]}; x++)); do
			case $pass in
			0) [[ ${V_ACT[$x]} == failed ]] || must_down "$x" || continue ;;
			1) [[ ${V_ACT[$x]} != failed && ${V_SUB[$x]} == running ]] || continue ;;
			*) [[ ${V_ACT[$x]} != failed && ${V_SUB[$x]} != running ]] && ! must_down "$x" || continue ;;
			esac
			V_ORD+=("$x")
		done
	done
	for x in ${V_ORD[@]+"${V_ORD[@]}"}; do
		if [[ ${V_ACT[$x]} == failed ]] || must_down "$x"; then
			FAIL_ORD+=("$x")
		elif [[ ${V_RST[$x]} =~ ^[0-9]+$ ]] && ((V_RST[x] > 3)); then
			FAIL_ORD+=("$x")
		fi
	done
	svc_summary
	return 0
}

svc_boot_parts() { # "Startup finished in 2.1s (kernel) + 5.3s (userspace)" -> BOOT_PARTS
	# One "name|ms|code|time" part per phase, for the boot sheet's stack.
	local s=$1 p t nm c
	BOOT_PARTS=()
	s=${s#*" in "}
	[[ $s == *"("* ]] || return 0
	while [[ -n $s ]]; do
		p=${s%%" + "*}
		if [[ $p == "$s" ]]; then s=""; else s=${s#*" + "}; fi
		[[ $p == *" ("*")" ]] || continue
		t=${p%% (*}
		nm=${p##* (}
		nm=${nm%)}
		dur_ms "$t"
		case $nm in
		kernel) c=c ;;
		userspace) c=a ;;
		initrd) c=y ;;
		*) c=d ;;
		esac
		BOOT_PARTS+=("$nm|$DM|$c|$t")
	done
	return 0
}

svc_summary() { # once per scan: state counts, the memory and boot rankings
	# The panes read these per frame; a ranking over all units is not
	# recomputed per frame (hundreds of units on Windows).
	local x k b n bv
	SUM_RUN=0 SUM_FAIL=0 SUM_STOP=0 SUM_MID=0 MEM_TOP="" BOOT_TOP="" BOOT_MS=0
	for ((x = 0; x < ${#V_UNIT[@]}; x++)); do
		[[ ${V_KIND[$x]} == tpl ]] && continue
		svc_state "$x"
		case $SC2 in
		g) SUM_RUN=$((SUM_RUN + 1)) ;;
		r) SUM_FAIL=$((SUM_FAIL + 1)) ;;
		y) SUM_MID=$((SUM_MID + 1)) ;;
		*) SUM_STOP=$((SUM_STOP + 1)) ;;
		esac
	done
	# Top 6 by memory, then the 8 slowest boot units (the blame list is at
	# most 40 rows): a selection pass per place, no sort.
	for ((n = 0; n < 6; n++)); do
		b=-1 bv=0
		for ((x = 0; x < ${#V_UNIT[@]}; x++)); do
			[[ ${V_MEM[$x]} =~ ^[0-9]+$ ]] && ((10#${V_MEM[$x]} > bv)) || continue
			[[ " $MEM_TOP " == *" $x "* ]] && continue
			b=$x bv=$((10#${V_MEM[$x]}))
		done
		((b < 0)) && break
		MEM_TOP+="${MEM_TOP:+ }$b"
	done
	for ((n = 0; n < 8; n++)); do
		b=-1 bv=-1
		for ((x = 0; x < ${#A_MS[@]}; x++)); do
			((A_MS[x] > bv)) || continue
			[[ " $BOOT_TOP " == *" $x "* ]] && continue
			b=$x bv=${A_MS[$x]}
		done
		((b < 0)) && break
		BOOT_TOP+="${BOOT_TOP:+ }$b"
	done
	if [[ -n $BOOT_TOTAL ]]; then
		dur_ms "$BOOT_TOTAL"
		BOOT_MS=$DM
	fi
	return 0
}

# --- Job control ----------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading services…"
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
			toast "could not read the services — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

# --- Lists ------------------------------------------------------------------
boot_short() { # boot state -> BS (fits the 7-cell aux column)
	case $1 in
	enabled) BS=boot ;;
	enabled-runtime) BS="boot*" ;;
	disabled) BS=off ;;
	indirect) BS=indir ;;
	generated) BS=gen ;;
	delayed) BS=delay ;;
	"") BS=- ;;
	*) BS=$1 ;;
	esac
}

svc_state() { # index -> SS (status word) and SC2 (dot code)
	local i=$1
	if [[ ${V_KIND[$i]} == tpl ]]; then
		local w n=0
		for w in ${V_EXTRA[$i]}; do n=$((n + 1)); done
		SS="$n inst"
		SC2=d
		((n)) && SC2=g
		return
	fi
	SS=${V_SUB[$i]:-${V_ACT[$i]}}
	case ${V_ACT[$i]} in
	failed) SC2=r ;;
	active | reloading) SC2=g ;;
	activating | deactivating) SC2=y ;;
	*) SC2=d ;;
	esac
	[[ ${V_SUB[$i]} == paused ]] && SC2=y
	[[ $SS == dead ]] && SS=stopped
	[[ ${V_BOOT[$i]} == masked && ${V_ACT[$i]} != active ]] && SS=masked
	if [[ ${V_RST[$i]} =~ ^[0-9]+$ ]] && ((V_RST[i] > 3)) && [[ $SC2 != r ]]; then
		SS=looping
		SC2=y
	fi
	if [[ $SC2 != r ]] && must_down "$i"; then SS=down SC2=r; fi
}

sock_state() { # index -> SS / SC2
	case ${K_ACT[$1]} in
	active)
		SC2=g SS=${K_SUB[$1]}
		[[ $SS == running ]] && SS="in use"
		;;
	failed) SS=failed SC2=r ;;
	activating) SS=starting SC2=y ;;
	*) SS=stopped SC2=d ;;
	esac
	[[ ${K_BOOT[$1]} == masked && ${K_ACT[$1]} != active ]] && SS=masked
	return 0
}

timer_state() { # index -> SS / SC2
	case ${T_ACT[$1]} in
	active) SS=waiting SC2=g ;;
	failed) SS=failed SC2=r ;;
	activating) SS=starting SC2=y ;;
	*) SS=stopped SC2=d ;;
	esac
}

boot_code() { # ms -> SC2
	SC2=g
	(($1 >= 5000)) && SC2=y
	(($1 >= 30000)) && SC2=r
	return 0
}

boot_word() { # ms -> BW (fits 10 cells)
	local ms=$1
	if ((ms < 1000)); then
		BW="${ms}ms"
	elif ((ms < 60000)); then
		BW="$((ms / 1000)).$(((ms % 1000) / 100))s"
	else
		BW="$((ms / 60000))m $(((ms % 60000) / 1000))s"
	fi
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(SERVICE STATE BOOT MEMORY:7:r PID:7:r SINCE:16 RESTARTS:8:r ABOUT:48) ;;
	1) COLH=(SERVICE STATE BOOT RESULT:14 SINCE:16 RESTARTS:8:r ABOUT:48) ;;
	2) COLH=(TIMER STATE BOOT NEXT:16 LAST:16 SCHEDULE:28 RUNS:24) ;;
	3) COLH=(UNIT TIME "" SHARE:5:r STATE:10 ABOUT:48) ;;
	4) COLH=(UNIT STATE BOOT STARTS:28 "WAITS FOR:40" OPEN:5:r ABOUT:40) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 k m="" d
	case $SHEET in
	0 | 1)
		[[ ${V_MEM[i]} =~ ^[0-9]+$ ]] && kb_human "${V_MEM[i]}" && m=$KBH
		d=${V_DESC[i]}
		[[ $d == "${V_NAME[i]}" ]] && d=""
		k=${V_RST[i]}
		[[ $k == 0 ]] && k=""
		if ((SHEET == 0)); then
			ROWC=("$m" "${V_PID[i]}" "${V_SINCE[i]:0:16}" "$k" "$d")
		else
			ROWC=("${V_RES[i]}" "${V_SINCE[i]:0:16}" "$k" "$d")
		fi
		;;
	2)
		ROWC=("${T_NEXT[i]:0:16}" "${T_LAST[i]:0:16}" "${T_CAL[i]}" "${T_TRIG[i]}")
		;;
	3)
		d=""
		((BOOT_MS > 0)) && m=$((A_MS[i] * 100 / BOOT_MS))
		[[ -n $m ]] && {
			((m > 100)) && m=100
			m+=%
		}
		for ((k = 0; k < ${#V_UNIT[@]}; k++)); do
			[[ ${V_UNIT[k]} == "${A_UNIT[i]}" ]] || continue
			svc_state "$k"
			d=${V_DESC[k]}
			ROWC=("$m" "$SS" "$d")
			return 0
		done
		ROWC=("$m" "" "")
		;;
	4)
		k=${K_CON[i]}
		[[ $k == 0 ]] && k=""
		ROWC=("${K_RUNS[i]}" "${K_WHAT[i]}" "$k" "${K_DESC[i]}")
		;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i nocase=0
	CNT=("${#V_UNIT[@]}" "${#FAIL_ORD[@]}" "${#T_UNIT[@]}" "" "${#K_UNIT[@]}")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	case $SHEET in
	0)
		for i in ${V_ORD[@]+"${V_ORD[@]}"}; do
			svc_state "$i"
			boot_short "${V_BOOT[$i]}"
			add_row "$i" "${V_NAME[$i]}" "$SS" "$SC2" "$BS" \
				"${V_NAME[$i]} ${V_DESC[$i]} ${V_ACT[$i]} ${V_SUB[$i]} ${V_BOOT[$i]} $SS"
		done
		;;
	1)
		for i in ${FAIL_ORD[@]+"${FAIL_ORD[@]}"}; do
			svc_state "$i"
			boot_short "${V_BOOT[$i]}"
			add_row "$i" "${V_NAME[$i]}" "$SS" "$SC2" "$BS" \
				"${V_NAME[$i]} ${V_DESC[$i]} ${V_RES[$i]} $SS"
		done
		;;
	2)
		for ((i = 0; i < ${#T_UNIT[@]}; i++)); do
			timer_state "$i"
			boot_short "${T_BOOT[$i]}"
			add_row "$i" "${T_NAME[$i]}" "$SS" "$SC2" "$BS" \
				"${T_NAME[$i]} ${T_TRIG[$i]} ${T_CAL[$i]} ${T_DESC[$i]} $SS"
		done
		;;
	3)
		for ((i = 0; i < ${#A_UNIT[@]}; i++)); do
			boot_word "${A_MS[$i]}"
			boot_code "${A_MS[$i]}"
			add_row "$i" "${A_UNIT[$i]%.service}" "$BW" "$SC2" "" "${A_UNIT[$i]}"
		done
		;;
	4)
		for ((i = 0; i < ${#K_UNIT[@]}; i++)); do
			sock_state "$i"
			boot_short "${K_BOOT[$i]}"
			add_row "$i" "${K_UNIT[$i]}" "$SS" "$SC2" "$BS" \
				"${K_UNIT[$i]} ${K_RUNS[$i]} ${K_WHAT[$i]} ${K_DESC[$i]} $SS"
		done
		;;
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

# --- Details ----------------------------------------------------------------
fmt_ns() { # ns -> FT
	local s=$(($1 / 1000000000)) ms=$((($1 / 1000000) % 1000))
	if ((s >= 3600)); then
		FT="$((s / 3600))h $(((s % 3600) / 60))m"
	elif ((s >= 60)); then
		FT="$((s / 60))m $((s % 60))s"
	else
		FT="${s}.$((ms / 100))s"
	fi
}

bk_label() { # -> BKL, the backend as the user knows it
	case $BK in
	systemd) BKL=systemd ;;
	openrc) BKL=OpenRC ;;
	launchd) BKL=launchd ;;
	windows) BKL="Windows services" ;;
	sysv) BKL="SysV init" ;;
	*) BKL=$BK ;;
	esac
}

prim_label() { # -> PRIM, what Enter does for the selection
	PRIM=actions
	case $BK in
	pending) PRIM=wait ;;
	none) PRIM=retry ;;
	esac
	[[ $BK == pending || $BK == none ]] && return
	if ! sel_gi; then
		PRIM=refresh
		return
	fi
	case $SHEET in
	0 | 1)
		[[ ${V_KIND[$GI]} == tpl ]] && PRIM="start an instance"
		;;
	2) PRIM="run now" ;;
	3) PRIM="critical chain" ;;
	4) PRIM=status ;;
	esac
}

det_missing() {
	DL=()
	if [[ $BK == pending ]]; then
		DL+=("${DI}reading services…${R}")
		return
	fi
	DL+=("${RE}no service manager found${R}")
	DL+=("")
	dl_wrap "$TX" "This tool drives systemd (systemctl), OpenRC (rc-service), launchd (launchctl), SysV init (service) and Windows services (sc.exe). None of them answered on this host."
	DL+=("")
	dl_wrap "$DI" "Set SERVICES_BACKEND to force one, then press r."
}

det_empty() {
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	bk_label
	case $SHEET in
	0)
		DL+=("${DI}no services${R}")
		[[ -n $BK_NOTE ]] && {
			DL+=("")
			dl_wrap "$YE" "$BK_NOTE"
		}
		if [[ $BK == systemd || $BK == launchd ]]; then
			DL+=("")
			dl_keys "S|switch to the ${SCOPE/system/user} scope" "i|new service"
		fi
		;;
	1)
		DL+=("${GR}✔ nothing has failed${R}")
		DL+=("")
		dl_wrap "$TX" "Failed services and services that keep restarting (more than 3 restarts) show up here, with their last log lines."
		svc_states_stack
		;;
	2)
		DL+=("${DI}no timers${R}")
		DL+=("")
		if [[ $BK == systemd || $BK == launchd ]]; then
			dl_wrap "$TX" "systemd timers and launchd interval jobs appear here."
		else
			dl_wrap "$TX" "$BKL has no timers of its own — scheduled jobs live in cron (the cron tool)."
		fi
		;;
	3)
		DL+=("${DI}no boot timing${R}")
		DL+=("")
		dl_wrap "$TX" "Startup times come from systemd-analyze (systemd hosts; not inside most containers)."
		;;
	4)
		DL+=("${DI}no socket or path units${R}")
		DL+=("")
		dl_wrap "$TX" "systemd can wait on a port or a file for a service and start it on first use. Other service managers have no such units."
		;;
	esac
}

jump_to() { # service index -> JT : the logs tool, or apps for a unit that keeps other programs running
	JT=""
	((SHEET <= 1)) && [[ ${V_KIND[$1]} != tpl ]] || return 0
	JT=logs
	case ${V_NAME[$1]%.service} in pm2 | pm2-* | pm2.* | supervisor | supervisord | *.supervisor) JT=apps ;; esac
	case ${V_DESC[$1]} in "PM2 process manager" | "Supervisor process control system"*) JT=apps ;; esac
	return 0
}

det_svc() {
	local i=$1 k n=0 lbl=log
	svc_state "$i"
	det_head "${V_NAME[$i]}"
	if [[ ${V_KIND[$i]} == tpl ]]; then
		det_state "$SC2" "template · $SS"
		det_field boot "${V_BOOT[$i]:--}"
		det_list inst "${V_EXTRA[$i]}" " "
		det_field unit "${V_PATH[$i]:--}"
		DL+=("")
		dl_wrap "$DI" "A template runs as name@instance. Enter starts a new instance; select an instance row to manage it."
		cta_mark
		prim_label
		dl_cta "$SC2" "$SS" "$PRIM"
		dl_keys "v|view" "A|boot" "D|deps"
		return
	fi
	if [[ -n ${V_SUB[$i]} && ${V_SUB[$i]} != "${V_ACT[$i]}" ]]; then
		det_state "$SC2" "${V_ACT[$i]} (${V_SUB[$i]})"
	else
		det_state "$SC2" "${V_ACT[$i]}"
	fi
	[[ -n ${V_SINCE[$i]} ]] && det_field since "${V_SINCE[$i]}"
	det_field boot "${V_BOOT[$i]:--}"
	must_on "${V_UNIT[$i]}" && det_field mark "must run"
	for ((k = 0; k < ${#K_UNIT[@]}; k++)); do
		[[ " ${K_RUNS[$k]} " == *" ${V_UNIT[$i]} "* && ${K_ACT[$k]} == active ]] && det_field "${K_KIND[$k]}" "${K_UNIT[$k]} starts it"
	done
	[[ -n ${V_DESC[$i]} && ${V_DESC[$i]} != "${V_NAME[$i]}" ]] && det_field about "${V_DESC[$i]}"
	[[ -n ${V_PID[$i]}${V_CPU[$i]}${V_RES[$i]} || ${V_RST[$i]:-0} != 0 ]] && det_sub "process"
	[[ -n ${V_PID[$i]} ]] && det_field pid "${V_PID[$i]}"
	if [[ -n ${V_CPU[$i]} ]]; then
		fmt_ns "${V_CPU[$i]}"
		det_field cpu "$FT"
	fi
	if [[ ${V_RST[$i]} =~ ^[0-9]+$ ]] && ((V_RST[i] > 0)); then
		# More than 3 restarts is "looping" (the failed sheet's rule).
		local rc=g rmx=12
		((V_RST[i] > 3)) && rc=y
		((V_RST[i] > rmx)) && rmx=${V_RST[$i]}
		det_ruler_row restarts "${V_RST[$i]}" 3 10 "$rmx" "${V_RST[$i]}" "$rc"
	fi
	[[ -n ${V_POL[$i]} ]] && det_field policy "Restart=${V_POL[$i]}"
	[[ -n ${V_RES[$i]} ]] && det_field result "${V_RES[$i]}"
	if [[ ${V_MEM[$i]} =~ ^[0-9]+$ ]]; then
		# Its memory against the services that use the most (the scan's
		# ranking), this one in the accent; alone it is a plain row.
		local -a bars=()
		local x on=0
		for x in $MEM_TOP; do
			kb_human "${V_MEM[$x]}"
			if ((x == i)); then
				bars+=("${V_NAME[$x]}|${V_MEM[$x]}|$KBH|a")
				on=1
			else
				bars+=("${V_NAME[$x]}|${V_MEM[$x]}|$KBH")
			fi
		done
		if ((! on)); then
			kb_human "${V_MEM[$i]}"
			bars+=("${V_NAME[$i]}|${V_MEM[$i]}|$KBH|a")
		fi
		if ((${#bars[@]} > 1)); then
			det_sub "memory vs largest"
			det_bars 0 "${bars[@]}"
		else
			kb_human "${V_MEM[$i]}"
			det_field memory "$KBH"
		fi
	fi
	det_sub "files"
	case $BK in
	systemd)
		det_field unit "${V_PATH[$i]:--}"
		det_list drop-in "${V_DROP[$i]}" ";"
		((V_VEND[i])) && [[ -n ${V_PATH[$i]} ]] && dl_wrap "$DI" "vendor unit — e adds a drop-in override, it never edits this file"
		;;
	openrc)
		det_field script "${V_PATH[$i]}"
		[[ -n ${V_DROP[$i]} ]] && det_field conf "${V_DROP[$i]}"
		[[ -n ${V_EXTRA[$i]} ]] && det_field levels "${V_EXTRA[$i]}"
		;;
	launchd)
		det_field plist "${V_PATH[$i]:-not found}"
		det_field domain "${V_EXTRA[$i]}"
		;;
	windows)
		[[ -n ${V_EXTRA[$i]} ]] && det_field image "${V_EXTRA[$i]}"
		((ADMIN)) || dl_wrap "$YE" "changes need an elevated Git Bash (Run as administrator)"
		;;
	sysv)
		det_field script "${V_PATH[$i]}"
		((V_VEND[i])) && dl_wrap "$DI" "not written by this tool — a package update may overwrite an edit"
		;;
	esac
	for ((k = 0; k < ${#G_UNIT[@]}; k++)); do
		[[ ${G_UNIT[$k]} == "${V_UNIT[$i]}" ]] || continue
		((n == 0)) && det_sub "recent log"
		ctl_clean lbl "${G_TEXT[$k]}"
		dl_wrap "$DI" "$lbl"
		n=$((n + 1))
	done
	((SHEET == 1)) && svc_states_stack
	cta_mark
	prim_label
	dl_cta "$SC2" "$SS" "$PRIM"
	local tk=t
	jump_to "$i"
	if [[ ${V_ACT[$i]} == active || ${V_ACT[$i]} == activating ]]; then
		tk="t|stop"
	else
		tk="t|start"
	fi
	local bk="A|boot on"
	case ${V_BOOT[$i]} in enabled | auto | delayed | boot | system) bk="A|boot off" ;; esac
	case $BK in
	systemd)
		if [[ ${V_ACT[$i]} == failed ]]; then
			dl_keys "$tk" "L|logs" "c|clear failed" "R|restart" "H|why" "v|view" "e|override" "$bk" "O|open $JT tool"
		else
			dl_keys "$tk" "R|restart" "L|logs" "$bk" "v|view" "e|override" "m|limits" "V|env" "X|harden" "D|deps" "O|open $JT tool"
		fi
		;;
	openrc) dl_keys "$tk" "R|restart" "$bk" "v|view" "e|conf.d" "L|logs" "O|open $JT tool" ;;
	launchd) dl_keys "$tk" "R|restart" "$bk" "v|view" "e|plist" "L|logs" "O|open $JT tool" ;;
	windows) dl_keys "$tk" "R|restart" "A|start type" "v|view" "e|config" "F|recovery" "d|remove" "D|deps" "L|events" "O|open $JT tool" ;;
	sysv)
		if ((V_VEND[i])); then
			dl_keys "$tk" "R|restart" "L|logs" "$bk" "v|view" "e|script" "D|deps" "T|verify" "i|new" "O|open $JT tool"
		else
			dl_keys "$tk" "R|restart" "L|logs" "$bk" "v|view" "e|script" "d|remove" "D|deps" "T|verify" "O|open $JT tool"
		fi
		;;
	esac
}

det_timer() {
	local i=$1
	timer_state "$i"
	det_head "${T_NAME[$i]}"
	det_state "$SC2" "$SS"
	det_field next "${T_NEXT[$i]:--}"
	det_field last "${T_LAST[$i]:--}"
	det_field schedule "${T_CAL[$i]:--}"
	det_field triggers "${T_TRIG[$i]:--}"
	det_field boot "${T_BOOT[$i]:--}"
	[[ -n ${T_DESC[$i]} ]] && det_field about "${T_DESC[$i]}"
	# The service it runs (Unit=, else foo.timer -> foo.service), when the scan
	# has it: its state and how the last run ended.
	local k u=${T_TRIG[$i]%% *}
	[[ -n $u ]] || u=${T_UNIT[$i]%.timer}.service
	for ((k = 0; k < ${#V_UNIT[@]}; k++)); do
		[[ ${V_UNIT[$k]} == "$u" ]] || continue
		det_sub "runs"
		svc_state "$k"
		det_field unit "$u"
		det_field state "$SS"
		[[ -n ${V_RES[$k]} ]] && det_field result "${V_RES[$k]}"
		timer_state "$i"
		break
	done
	cta_mark
	prim_label
	dl_cta "$SC2" "$SS" "$PRIM"
	dl_keys "t|start/stop" "A|boot" "v|view" "L|logs"
}

det_sock() {
	local i=$1 k u
	sock_state "$i"
	det_head "${K_UNIT[$i]}"
	det_state "$SC2" "$SS"
	if [[ ${K_KIND[$i]} == path ]]; then det_list watches "${K_WHAT[$i]}" ";"; else det_list listens "${K_WHAT[$i]}" ";"; fi
	[[ ${K_CON[$i]:-0} == 0 ]] || det_field open "${K_CON[$i]} connections"
	[[ ${K_ACC[$i]:-0} == 0 ]] || det_field accepted "${K_ACC[$i]} since it started"
	det_field boot "${K_BOOT[$i]:--}"
	[[ -n ${K_DESC[$i]} ]] && det_field about "${K_DESC[$i]}"
	det_field unit "${K_PATH[$i]:--}"
	det_sub "starts"
	[[ -n ${K_RUNS[$i]} ]] || DL+=("${DI}an instance for each connection${R}")
	for u in ${K_RUNS[$i]}; do
		SS=""
		for ((k = 0; k < ${#V_UNIT[@]}; k++)); do
			[[ ${V_UNIT[$k]} == "$u" ]] && svc_state "$k" && break
		done
		det_field unit "$u"
		[[ -n $SS ]] && det_field state "$SS"
	done
	sock_state "$i"
	cta_mark
	prim_label
	dl_cta "$SC2" "$SS" "$PRIM"
	dl_keys "t|start/stop" "A|boot" "v|view" "L|logs"
}

det_boot() {
	local i=$1 k u=${A_UNIT[$1]}
	boot_word "${A_MS[$i]}"
	boot_code "${A_MS[$i]}"
	det_head "${u%.service}"
	det_field time "${A_TIME[$i]}"
	if ((BOOT_MS > 0)); then
		# Its start time as a share of the whole boot (units start in
		# parallel, so the shares do not add up to 100 %).
		local pc=$((A_MS[i] * 100 / BOOT_MS))
		((pc > 100)) && pc=100
		det_meter_row share "$pc" "$pc% of $BOOT_TOTAL" "$SC2"
	elif [[ -n $BOOT_TOTAL ]]; then
		det_field total "$BOOT_TOTAL"
	fi
	for ((k = 0; k < ${#V_UNIT[@]}; k++)); do
		[[ ${V_UNIT[$k]} == "$u" ]] || continue
		svc_state "$k"
		det_field state "$SS"
		[[ -n ${V_DESC[$k]} ]] && det_field about "${V_DESC[$k]}"
		break
	done
	if ((${#BOOT_PARTS[@]})); then
		det_sub "boot phases"
		det_stack "$BOOT_TOTAL" "${BOOT_PARTS[@]}"
	fi
	local -a bars=()
	local x on=0
	for x in $BOOT_TOP; do
		if ((x == i)); then
			bars+=("${A_UNIT[$x]%.service}|${A_MS[$x]}|${A_TIME[$x]}|a")
			on=1
		else
			boot_code "${A_MS[$x]}"
			bars+=("${A_UNIT[$x]%.service}|${A_MS[$x]}|${A_TIME[$x]}|$SC2")
		fi
	done
	((on)) || bars+=("${A_UNIT[$i]%.service}|${A_MS[$i]}|${A_TIME[$i]}|a")
	if ((${#bars[@]} > 1)); then
		det_sub "slowest units"
		det_bars 0 "${bars[@]}"
	fi
	boot_code "${A_MS[$i]}"
	DL+=("")
	dl_wrap "$DI" "Time the unit spent starting. A slow unit may simply wait on another one: Enter shows its critical chain."
	cta_mark
	dl_cta "$SC2" "$BW" "critical chain"
	dl_keys "v|full blame"
}

svc_states_stack() { # the whole host's services as one state stack (failed sheet)
	det_sub "all services"
	det_stack states "running|$SUM_RUN|g|$SUM_RUN" "failed|$SUM_FAIL|r|$SUM_FAIL" \
		"other|$SUM_MID|y|$SUM_MID" "stopped|$SUM_STOP|d|$SUM_STOP"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $BK == pending || $BK == none ]]; then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0 | 1) det_svc "$GI" ;;
	2) det_timer "$GI" ;;
	3) det_boot "$GI" ;;
	4) det_sock "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0 | 1)
		case $BK in
		systemd) KK=("t|start/stop" "R|restart" "L|logs" "A|boot" "v|view" "e|override" "m|limits" "V|env" "H|restarts" "X|harden" "W|must run" "f|log by time" "c|clear" "i|new" "d|remove" "M|mask" "D|deps" "T|verify" "S|scope") ;;
		openrc) KK=("t|start/stop" "R|restart" "L|logs" "A|boot" "v|view" "e|conf.d" "W|must run" "c|clear" "i|new" "d|remove" "D|deps" "T|verify") ;;
		launchd) KK=("t|start/stop" "R|restart" "L|logs" "A|boot" "v|view" "e|plist" "W|must run" "i|new" "d|remove" "T|verify" "S|scope") ;;
		windows) KK=("t|start/stop" "R|restart" "A|start type" "L|events" "v|view" "e|config" "F|recovery" "H|stops" "W|must run" "D|deps" "T|verify" "i|new" "d|remove") ;;
		sysv) KK=("t|start/stop" "R|restart" "L|logs" "A|boot" "v|view" "e|script" "W|must run" "i|new" "d|remove" "D|deps" "T|verify") ;;
		*) KK=() ;;
		esac
		;;
	2 | 4) KK=("t|start/stop" "A|boot" "v|view" "L|logs" "f|log by time") ;;
	3) KK=("v|blame") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0 | 1)
		ST_C="  ${GR}●${R}${DI} running  ${R}${YE}●${R}${DI} starting / looping  ${R}${RE}●${R}${DI} failed  ${R}${DI}○ stopped${R}"
		ST_P="  ● running  ● starting / looping  ● failed  ○ stopped"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} waiting  ${R}${RE}●${R}${DI} failed  ${R}${DI}○ stopped${R}"
		ST_P="  ● waiting  ● failed  ○ stopped"
		;;
	4)
		ST_C="  ${GR}●${R}${DI} listening / in use  ${R}${RE}●${R}${DI} failed  ${R}${DI}○ stopped${R}"
		ST_P="  ● listening / in use  ● failed  ○ stopped"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} under 5s  ${R}${YE}●${R}${DI} under 30s  ${R}${RE}●${R}${DI} slower${R}"
		ST_P="  ● under 5s  ● under 30s  ● slower"
		;;
	esac
}

sheet_counts() {
	local n=0 f=0 i
	for ((i = 0; i < ${#V_UNIT[@]}; i++)); do
		[[ ${V_SUB[$i]} == running ]] && n=$((n + 1))
		[[ ${V_ACT[$i]} == failed ]] && f=$((f + 1))
	done
	case $SHEET in
	3) CNP="${COUNT} shown${BOOT_TOTAL:+  ·  boot $BOOT_TOTAL}" ;;
	*) CNP="${COUNT} shown  ·  ${n} running  ·  ${f} failed" ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local f=${#FAIL_ORD[@]}
	case $BK in
	pending)
		H2P="services …"
		H2="${DI}${H2P}${R}"
		;;
	none)
		H2P="no service manager"
		H2="${RE}${H2P}${R}"
		;;
	*)
		H2P="${BK_VER:-$BK}  ·  ${SCOPE}"
		H2="${DI}${H2P}${R}"
		if ((f)); then
			H2P+="  ·  $f failed"
			H2+="${DI}  ·  ${R}${RE}$f failed${R}"
		fi
		if (($1 < 100)); then
			H2P="${BK}  ·  ${SCOPE}"
			H2="${DI}${H2P}${R}"
			((f)) && {
				H2P+="  ·  $f!"
				H2+="${DI}  ·  ${R}${RE}$f!${R}"
			}
		fi
		;;
	esac
}

empty_msg() {
	case $BK in
	pending) EMSG="reading services…" ;;
	none) EMSG="no service manager found — r retries" ;;
	*) if [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; else EMSG="nothing here"; fi ;;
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
	w_root | r_root)
		if [[ $1 == w_root ]] && writable "$2"; then
			:
		elif [[ $1 == r_root && -r $2 ]]; then
			:
		else
			pre=${SUDO:+sudo }
		fi
		shift 2
		;;
	esac
	case $1 in
	wsc) set -- sc.exe "${@:2}" ;;
	wcmd) set -- "${@:2}" ;;
	win_restart) set -- sc.exe stop "$2" "&&" sc.exe start "$2" ;;
	sd) [[ $SCOPE == user ]] && set -- systemctl --user "${@:2}" || set -- systemctl "${@:2}" ;;
	sda) [[ $SCOPE == user ]] && set -- systemd-analyze --user "${@:2}" || set -- systemd-analyze "${@:2}" ;;
	jctl) [[ $SCOPE == user ]] && set -- journalctl --user "${@:2}" || set -- journalctl "${@:2}" ;;
	esac
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		"&&") SHOWN+="&& " ;;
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}5${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      status + actions menu"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh"
		""
		"${A}services${R}       ${B}t${R} start/stop ${DI}·${R} ${B}R${R} restart ${DI}·${R} ${B}A${R} start at boot"
		"               ${B}L${R} logs ${DI}·${R} ${B}v${R} view unit ${DI}·${R} ${B}D${R} dependencies"
		"               ${B}O${R} open the logs tool"
		"               ${B}e${R} edit override / script / Windows config"
		"               ${B}E${R} edit the full unit (systemd)"
		"               ${B}M${R} mask ${DI}·${R} ${B}c${R} clear failed ${DI}·${R} ${B}T${R} verify the unit"
		"               ${B}i${R} new from a template ${DI}·${R} ${B}d${R} remove your own"
		"               ${B}m${R} limits ${DI}·${R} ${B}V${R} environment ${DI}·${R} ${B}X${R} hardening"
		"               ${B}H${R} why it restarted ${DI}·${R} ${B}f${R} log by time"
		"               ${B}W${R} must run ${DI}·${R} ${B}F${R} recovery (Windows)"
		"${A}timers${R}         ${B}Enter${R} run now ${DI}·${R} ${B}t${R} start/stop ${DI}·${R} ${B}A${R} boot"
		"${A}sockets${R}        ${B}Enter${R} status ${DI}·${R} ${B}t${R} start/stop ${DI}·${R} ${B}A${R} boot"
		"${A}boot${R}           ${B}Enter${R} critical chain ${DI}·${R} ${B}v${R} full blame"
		"${A}scope${R}          ${B}S${R} system ↔ user services (systemd, launchd)"
		"${A}safety${R}         sshd is tested (sshd -t) before a restart"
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
need_bk() { # 0 when a backend answered, else a toast
	case $BK in
	pending)
		toast "still reading services…" "$YE"
		return 1
		;;
	none)
		toast "no service manager found — r retries" "$RE"
		return 1
		;;
	esac
	return 0
}

writes_ok() { # 0 when this backend can change services (else a toast)
	case $BK in
	windows)
		((ADMIN)) && return 0
		toast "changing Windows services needs an elevated Git Bash (Run as administrator)" "$YE"
		return 1
		;;
	sysv | openrc)
		((ADMIN)) && return 0
		[[ -n $SUDO ]] && return 0
		bk_label
		toast "changing $BKL services needs root (sudo was not found)" "$RE"
		return 1
		;;
	systemd | launchd)
		[[ $SCOPE == user ]] && return 0
		((ADMIN)) && return 0
		[[ -n $SUDO ]] && return 0
		toast "changing system services needs root (sudo was not found)" "$RE"
		return 1
		;;
	esac
	return 0
}

sel_svc() { # -> GI on the services/failed sheets
	((SHEET <= 1)) || return 1
	sel_gi
}

is_ssh_unit() {
	local u=${1%.service}
	case ${u%.socket} in ssh | sshd | openssh | openssh-server | com.openssh.sshd) return 0 ;; esac
	return 1
}

ld_domain() { if [[ $SCOPE == user ]]; then LDD="gui/${UID:-501}"; else LDD=system; fi; }

svc_cmd() { # verb unit [index] -> SC (array) and NR (1 = system scope, runs through as_root)
	local v=$1 u=$2 i=${3:--1}
	SC=()
	NR=0
	case $BK in
	systemd)
		SC=(systemctl)
		[[ $SCOPE == user ]] && SC+=(--user)
		SC+=("$v" "$u")
		[[ $SCOPE == system ]] && NR=1
		;;
	openrc)
		NR=1
		case $v in
		enable) SC=(rc-update add "$u" "$RUNLEVEL") ;;
		disable) SC=(rc-update -a del "$u") ;;
		reset-failed) SC=(rc-service "$u" zap) ;;
		mask | unmask) return 1 ;;
		*) SC=(rc-service "$u" "$v") ;;
		esac
		;;
	launchd)
		ld_domain
		[[ $SCOPE == system ]] && NR=1
		local plist=""
		((i >= 0)) && plist=${V_PATH[$i]}
		if [[ $u == homebrew.mxcl.* && $SCOPE == user ]]; then
			# brew writes and removes the plist itself: start also means at login.
			case $v in
			start | stop | restart) SC=(brew services "$v" "${u#homebrew.mxcl.}") ;;
			enable | disable)
				if [[ -n $plist ]]; then SC=(launchctl "$v" "$LDD/$u"); elif [[ $v == enable ]]; then SC=(brew services start "${u#homebrew.mxcl.}"); else return 1; fi
				;;
			*) return 1 ;;
			esac
			return 0
		fi
		case $v in
		start)
			if ((i >= 0)) && [[ ${V_SUB[$i]} == unloaded ]]; then
				[[ -n $plist ]] || return 1
				SC=(launchctl bootstrap "$LDD" "$plist")
			else
				SC=(launchctl kickstart "$LDD/$u")
			fi
			;;
		stop) SC=(launchctl bootout "$LDD/$u") ;;
		restart) SC=(launchctl kickstart -k "$LDD/$u") ;;
		enable | disable) SC=(launchctl "$v" "$LDD/$u") ;;
		*) return 1 ;;
		esac
		;;
	windows)
		case $v in
		start | stop) SC=(wsc "$v" "$u") ;;
		restart) SC=(win_restart "$u") ;;
		*) return 1 ;;
		esac
		;;
	sysv)
		NR=1
		case $v in
		enable)
			sv_boot_argv "$u" on
			SC=("${SVB_ARGV[@]}")
			;;
		disable)
			sv_boot_argv "$u" off
			SC=("${SVB_ARGV[@]}")
			;;
		start | stop | restart | reload | status) SC=(service "$u" "$v") ;;
		mask | unmask | reset-failed) return 1 ;;
		*) return 1 ;;
		esac
		;;
	*) return 1 ;;
	esac
	((NR)) && SC=(as_root "${SC[@]}")
	return 0
}

win_stop_wait() { # name : stop, wait until it stopped (20 s)
	local n=0 out
	wsc stop "$1" >/dev/null 2>&1
	while ((n < 20)); do
		out=$(wsc query "$1" 2>/dev/null)
		[[ $out == *STOPPED* ]] && return 0
		sleep 1
		n=$((n + 1))
	done
	return 0
}

win_restart() { # name : stop, wait, start
	win_stop_wait "$1"
	wsc start "$1"
}

verb_title() { # verb -> VT ("Start", "Stop", …)
	case $1 in
	start) VT=Start ;;
	stop) VT=Stop ;;
	restart) VT=Restart ;;
	reload) VT=Reload ;;
	enable) VT="Enable at boot" ;;
	disable) VT="Disable at boot" ;;
	mask) VT=Mask ;;
	unmask) VT=Unmask ;;
	reset-failed) VT="Clear failed state" ;;
	*) VT=$1 ;;
	esac
}

verb_done() { # verb -> VD ("started", …)
	case $1 in
	start) VD=started ;;
	stop) VD=stopped ;;
	restart) VD=restarted ;;
	reload) VD=reloaded ;;
	enable) VD="enabled at boot" ;;
	disable) VD="disabled at boot" ;;
	mask) VD=masked ;;
	unmask) VD=unmasked ;;
	reset-failed) VD="failed state cleared" ;;
	*) VD="$1 done" ;;
	esac
}

needs_guard() { # verb unit -> 0 when the change could cut the operator off
	local u=${2%.service} nc=0 rc=1
	u=${u%.socket}
	case $1 in stop | restart | mask | disable) ;; *) return 1 ;; esac
	if is_ssh_unit "$u" && [[ -n ${SSH_CONNECTION:-} ]]; then return 0; fi
	if [[ $BK == windows ]] && ! shopt -q nocasematch; then # one name, written in different cases
		shopt -s nocasematch
		nc=1
	fi
	case $CRITICAL in *" $u "*) rc=0 ;; esac
	((nc)) && shopt -u nocasematch
	return "$rc"
}

guard_run() { # verb unit (open terminal) -> 0 to go ahead
	local u=${2%.service} a
	if is_ssh_unit "$u"; then
		if [[ -n ${SSH_CONNECTION:-} ]]; then
			printf '  %sYou are connected over SSH (%s).%s\n' "$YE" "${SSH_CONNECTION%% *}" "$R"
		fi
		local sb=""
		if [[ $BK == windows ]]; then # not the sshd that Git Bash brings: it has another config
			sb=${SYSTEMROOT:-C:/Windows}
			sb=${sb//\\//}/System32/OpenSSH/sshd.exe
			[[ -x $sb ]] || sb=""
		elif command -v sshd >/dev/null 2>&1; then
			sb=sshd
		elif [[ -x /usr/sbin/sshd ]]; then sb=/usr/sbin/sshd; fi
		if [[ -n $sb ]]; then
			printf '  %sTesting the sshd config first…%s\n' "$DI" "$R"
			if ! run_read as_root "$sb" -t; then
				printf '  %sThe sshd config test failed — not touching the service.%s\n' "$RE" "$R"
				return 1
			fi
		fi
		if [[ $1 != restart ]]; then
			printf '  %sStopping/masking sshd blocks new SSH logins until it runs again.%s\n' "$YE" "$R"
			ask_name a "  Type the service name to confirm: " "$u" "$2"
			[[ $a == "$u" || $a == "$2" ]] || {
				printf '  cancelled.\n'
				return 1
			}
			return 0
		fi
		confirm_yes "  Restart $u now? [y/N] "
		return
	fi
	printf '  %s%s is a core service: %s may break networking, logins or logging.%s\n' "$YE" "$u" "$1" "$R"
	confirm_yes "  Go ahead? [y/N] "
}

run_verb() { # verb unit index (open terminal) -> runs it; 0 on success
	local v=$1 u=$2 i=$3
	svc_cmd "$v" "$u" "$i" || {
		printf '  %s%s is not available on %s.%s\n' "$YE" "$v" "$BK" "$R"
		return 1
	}
	if needs_guard "$v" "$u"; then
		guard_run "$v" "$u" || return 1
	fi
	run_shown "${SC[@]}"
}

show_status() { # unit (open terminal): a short status after a change
	local u=$1
	case $BK in
	systemd) sd status --no-pager -n 0 "$u" 2>&1 | sed -n '1,4p' | sed 's/^/  /' ;;
	openrc) rc-service "$u" status 2>&1 | sed 's/^/  /' ;;
	windows) wsc query "$u" 2>&1 | sed -n '/STATE/p' ;;
	sysv) service "$u" status 2>&1 | sed -n '1,6p' | sed 's/^/  /' ;;
	esac
}

do_verb() { # verb : t / R / A / M / c on the selected service (or timer)
	local v=$1 u i=-1 a
	need_bk || return
	writes_ok || return
	action_busy && return
	case $SHEET in
	0 | 1)
		sel_svc || return
		i=$GI
		u=${V_UNIT[$i]}
		if [[ ${V_KIND[$i]} == tpl ]]; then
			tpl_start "$i"
			return
		fi
		;;
	2)
		sel_gi || return
		u=${T_UNIT[$GI]}
		;;
	4)
		sel_gi || return
		u=${K_UNIT[$GI]}
		;;
	*)
		not_here "${2:-$v}" "works on services, timers and sockets"
		return
		;;
	esac
	if ! svc_cmd "$v" "$u" "$i"; then
		bk_label
		toast "$v is not available on $BKL" "$YE"
		return
	fi
	verb_title "$v"
	verb_done "$v"
	# Quick (background, spinner) when nothing can prompt; else in the open.
	if ! needs_guard "$v" "$u" && [[ $v != mask ]] && { ((NR == 0)) || [[ -z $SUDO ]]; }; then
		quick "${VT} ${u%.service}…" "${u%.service} $VD" "${SC[@]}"
		return
	fi
	term_open "$VT — ${u%.service}"
	if [[ $v == mask ]]; then
		printf '  %sA masked unit cannot be started at all, not even by other units, until it is unmasked (M again).%s\n\n' "$YE" "$R"
		confirm_yes "  Mask ${u%.service}? [y/N] " || {
			term_close "mask cancelled"
			return
		}
	fi
	if run_verb "$v" "$u" "$i"; then
		printf '\n'
		show_status "$u"
		term_close "✔ ${u%.service} $VD" "$GR"
	else
		term_close "✖ ${u%.service}: $v failed or was cancelled" "$RE"
	fi
}

tpl_start() { # template index : start (and maybe enable) one instance
	local i=$1 inst a u
	term_open "Start an instance — ${V_NAME[$i]}"
	[[ -n ${V_EXTRA[$i]} ]] && printf '  running: %s\n\n' "${V_EXTRA[$i]}"
	ask inst "  instance name (e.g. a port, a user, a config name) "
	inst=${inst//[^A-Za-z0-9_.:-]/}
	if [[ -z $inst ]]; then
		term_close "cancelled"
		return
	fi
	u="${V_UNIT[$i]%@.service}@${inst}.service"
	svc_cmd start "$u" || return
	run_shown "${SC[@]}" || {
		term_close "✖ $u did not start" "$RE"
		return
	}
	ask a "  Also start it at boot? [y/N] "
	if [[ $a == [yY]* ]]; then
		svc_cmd enable "$u"
		run_shown "${SC[@]}"
	fi
	term_close "✔ $u started" "$GR"
}

do_toggle() { # t
	local act
	case $SHEET in
	0 | 1)
		sel_svc || return
		act=${V_ACT[$GI]}
		;;
	2)
		sel_gi || return
		act=${T_ACT[$GI]}
		;;
	4)
		sel_gi || return
		act=${K_ACT[$GI]}
		;;
	*)
		not_here t "start/stop works on services, timers and sockets"
		return
		;;
	esac
	if [[ $act == active || $act == activating || $act == reloading ]]; then do_verb stop t; else do_verb start t; fi
}

do_boot() { # [enable|disable] : A ; without a verb, the other state
	local b
	need_bk || return
	case $SHEET in
	0 | 1)
		sel_svc || return
		b=${V_BOOT[$GI]}
		if [[ $BK == windows ]]; then
			win_start_type
			return
		fi
		;;
	2)
		sel_gi || return
		b=${T_BOOT[$GI]}
		;;
	4)
		sel_gi || return
		b=${K_BOOT[$GI]}
		;;
	*)
		not_here A "boot on/off works on services, timers and sockets"
		return
		;;
	esac
	case $b in
	masked)
		toast "masked — M unmasks it first" "$YE"
		return
		;;
	static)
		toast "static unit: started by others, it has no boot switch of its own" "$YE"
		return
		;;
	enabled | enabled-runtime) do_verb "${1:-disable}" b ;;
	*) do_verb "${1:-enable}" b ;;
	esac
}

win_start_type() { # A on Windows : auto / delayed-auto / demand / disabled
	writes_ok || return
	action_busy && return
	local n=${V_UNIT[$GI]} a t
	term_open "Start type — $n"
	printf '  now: %s\n\n' "${V_BOOT[$GI]}"
	ask a "  (a)utomatic, (d)elayed automatic, (m)anual, (x) disabled, Enter cancels: "
	case $a in
	[aA]*) t=auto ;;
	[dD]*) t=delayed-auto ;;
	[mM]*) t=demand ;;
	[xX]*) t=disabled ;;
	*)
		term_close "cancelled"
		return
		;;
	esac
	if [[ $t == disabled ]] && needs_guard disable "$n" && ! guard_run disable "$n"; then
		term_close "cancelled"
		return
	fi
	if run_shown wsc config "$n" start= "$t"; then term_close "✔ $n start type: $t" "$GR"; else term_close "✖ could not change $n" "$RE"; fi
}

win_edit_check() {
	[[ -n $vn$vb$vd$vt ]] && return 0
	form_bad vn "nothing to change — fill in a field, or Esc"
	return 1
}

win_edit() { # e on Windows : change the SCM record with sc config
	local n=$1 vn vb vd vt line bad=0 cut=0
	term_open "Edit — $n"
	form_new
	form_note "Empty fields stay as they are. Now:"
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in
		*DISPLAY_NAME* | *BINARY_PATH_NAME*) cut=0 ;;
		*DEPENDENCIES*) cut=1 ;;
		*[A-Z]*_*[A-Z]*" : "* | "") cut=0 && continue ;;
		*) ((cut)) || continue ;;
		esac
		form_note "$line"
	done < <(wsc qc "$n" 8192)
	form_note "A service binary must speak the SCM protocol; a plain program fails with 1053."
	form_add vn "display name" text
	form_add vb "binary path" text "" "the whole command line"
	form_add vd "depends on" text "" "service names separated by / — a single - clears them"
	form_add vt description text
	form_run Change win_edit_check || {
		term_close "edit cancelled"
		return
	}
	if [[ -n $vn ]]; then run_shown wsc config "$n" DisplayName= "$vn" || bad=1; fi
	if [[ -n $vd ]]; then run_shown wsc config "$n" depend= "${vd/#-/}" || bad=1; fi
	if [[ -n $vt ]]; then run_shown wsc description "$n" "$vt" || bad=1; fi
	if [[ -n $vb ]]; then
		if ! run_shown wsc config "$n" binPath= "$vb"; then
			bad=1
		elif confirm_yes "  Restart $n to use the new binary path? [y/N] "; then
			run_verb restart "$n" "$GI" || bad=1 # with the guard of a core service
		fi
	fi
	if ((bad)); then term_close "✖ $n: a change failed — see the output" "$RE"; else term_close "✔ $n changed" "$GR"; fi
}

do_mask() { # M
	need_bk || return
	sel_svc || {
		not_here M "mask works on services"
		return
	}
	[[ $BK == systemd ]] || {
		toast "mask is a systemd feature — A disables start at boot" "$YE"
		return
	}
	if [[ ${V_BOOT[$GI]} == masked ]]; then do_verb unmask M; else do_verb mask M; fi
}

do_clear() { # c
	need_bk || return
	sel_svc || {
		not_here c "clear failed works on services"
		return
	}
	case $BK in systemd | openrc) ;; *)
		toast "nothing to clear on this service manager" "$YE"
		return
		;;
	esac
	[[ ${V_ACT[$GI]} == failed || ${V_RST[$GI]:-0} != 0 || ${V_SUB[$GI]} == crashed ]] || {
		toast "${V_NAME[$GI]} has not failed" "$DI"
		return
	}
	do_verb reset-failed c
}

svc_journal() { # unit : its journal in the viewer, f follows live
	local -a c=(jctl)
	[[ $SCOPE == system && -n $SUDO ]] && c=(as_root journalctl)
	PB_FOLLOW=("${c[@]}" -u "$1" -n 50 -f --no-pager)
	page_journal "${c[@]}" --no-pager -q -o short-iso -u "$1"
}

svc_logfile() { # name : its own log file in the viewer, else the system log's lines about it
	local f
	for f in "/var/log/$1.log" "/var/log/$1/$1.log" "/var/log/$1/current" "/var/log/$1/error.log"; do
		[[ -f $f ]] || continue
		PB_FOLLOW=(r_root "$f" tail -n 50 -f "$f")
		page_file "$f" end
		return
	done
	PAGE_END=1 page sysv_log "$1"
}

log_unit() { # -> LU, whose log the selection means: for a timer or socket, what it starts
	LU=""
	((SHEET != 3)) && sel_gi || return 1
	case $SHEET in
	0 | 1) LU=${V_UNIT[$GI]} ;;
	2) LU=${T_TRIG[$GI]%% *} ;;
	4) LU=${K_RUNS[$GI]%% *} LU=${LU:-${K_UNIT[$GI]}} ;;
	esac
	[[ -n $LU ]]
}

do_logs() { # L : the selection's whole log, opened at its newest lines
	need_bk || return
	action_busy && return
	local u
	log_unit || {
		not_here L "logs work on services, timers and sockets"
		return
	}
	u=$LU
	case $BK in
	systemd)
		term_open "Logs — ${u%.service}"
		svc_journal "$u"
		term_close
		;;
	openrc | sysv)
		term_open "Logs — $u"
		svc_logfile "$u"
		term_close
		;;
	launchd)
		term_open "Logs — $u  (Ctrl-C stops)"
		run_read log stream --style compact --predicate "process == \"${u##*.}\" OR subsystem == \"$u\""
		term_close
		;;
	windows)
		term_open "Events — $u"
		page win_events "$u" "${V_DESC[$GI]}"
		term_close
		;;
	*) toast "no logs on this service manager" "$YE" ;;
	esac
}

WIN_STOPS=" and (EventID=7000 or EventID=7009 or EventID=7022 or EventID=7023 or EventID=7024 or EventID=7031 or EventID=7032 or EventID=7034)"
win_events() { # name display [more of the query] : Service Control Manager events that mention it
	local line blk="" hit=0 any=0
	while IFS= read -r line; do
		line=${line%$'\r'}
		if [[ $line == Event\[* ]]; then
			((hit)) && any=1 && printf '%s\n' "$blk"
			blk=$line hit=0
			continue
		fi
		blk+=$'\n'"$line"
		[[ $line == *"$1"* || (-n $2 && $line == *"$2"*) ]] && hit=1
	done < <(wcmd wevtutil.exe qe System "/q:*[System[Provider[@Name='Service Control Manager']${3:-}]]" /c:4000 /rd:true /f:text 2>&1)
	((hit)) && any=1 && printf '%s\n' "$blk"
	((any)) || printf '  nothing about %s in the system event log.\n' "$1"
	return 0
}

sysv_log() { # name : a snapshot of the system log lines that mention it
	local f
	for f in /var/log/messages /var/log/syslog; do
		[[ -f $f ]] || continue
		printf '# %s — lines that mention %s\n' "$f" "$1"
		r_root "$f" grep -i -- "$1" "$f"
		return 0
	done
	printf '  %sno log file found for %s (no /var/log/messages or /var/log/syslog).%s\n' "$YE" "$1" "$R"
}

do_view() { # v
	need_bk || return
	action_busy && return
	local i u
	case $SHEET in
	3)
		page sda blame --no-pager
		return
		;;
	2)
		sel_gi || return
		u=${T_UNIT[$GI]}
		case $BK in
		systemd) page sd cat "$u" ;;
		launchd) page cat "${T_DESC[$GI]}" ;;
		esac
		return
		;;
	4)
		sel_gi && page sd cat "${K_UNIT[$GI]}"
		return
		;;
	esac
	sel_svc || return
	i=$GI
	u=${V_UNIT[$i]}
	case $BK in
	systemd) page sd cat "$u" ;;
	openrc) page view_openrc "$u" ;;
	launchd) page view_launchd "$u" "${V_PATH[$i]}" ;;
	windows) page view_windows "$u" ;;
	sysv)
		if [[ -n ${V_PATH[$i]} ]]; then page r_root "${V_PATH[$i]}" cat "${V_PATH[$i]}"; else printf '  %sno init script found.%s\n' "$YE" "$R"; fi
		;;
	esac
}

view_openrc() {
	printf '# /etc/init.d/%s\n' "$1"
	cat "/etc/init.d/$1"
	if [[ -f /etc/conf.d/$1 ]]; then
		printf '\n# /etc/conf.d/%s (overrides)\n' "$1"
		cat "/etc/conf.d/$1"
	fi
	printf '\n# rc-service %s status\n' "$1"
	rc-service "$1" status
}

view_launchd() {
	ld_domain
	launchctl print "$LDD/$1"
	if [[ -n $2 ]]; then
		printf '\n# %s\n' "$2"
		cat "$2"
	fi
}

view_windows() {
	wsc qc "$1" 8192
	wsc qdescription "$1" 8192
	wsc queryex "$1"
	wsc qfailure "$1" 8192
}

do_deps() { # D
	need_bk || return
	sel_svc || {
		not_here D "dependencies work on services"
		return
	}
	local u=${V_UNIT[$GI]}
	case $BK in
	systemd) page deps_systemd "$u" ;;
	openrc) page sed -n '/^depend()/,/^}/p' "/etc/init.d/$u" ;;
	windows) page deps_windows "$u" ;;
	sysv) page deps_sysv "$u" ;;
	*) toast "dependencies are not available on $BK" "$YE" ;;
	esac
}

deps_sysv() { # name : its LSB header and the scripts that ask for it
	local f=$SERVICES_INITD/$1
	printf '# %s — LSB dependencies:\n' "$1"
	if [[ -r $f ]]; then
		grep -E '^#[[:space:]]*(Provides|Required-(Start|Stop)|Should-(Start|Stop)|X-(Start-Before|Stop-After)):' "$f" || printf '  (no LSB header found)\n'
	else
		printf '  (%s is not readable)\n' "$f"
	fi
	printf '\n# init scripts that name it in their Required/Should lines:\n'
	grep -lE "^#.*(Required|Should)-(Start|Stop):.*[[:space:]]$1([[:space:]]|$)" "$SERVICES_INITD"/* 2>/dev/null | sed 's#.*/##'
}

deps_systemd() {
	printf '# %s needs (requires, wants):\n' "$1"
	sd list-dependencies --no-pager "$1"
	printf '\n# needed by (reverse):\n'
	sd list-dependencies --reverse --no-pager "$1"
}

deps_windows() {
	printf '# %s depends on:\n' "$1"
	wsc qc "$1" 8192 | sed -n '/DEPENDENCIES/,/SERVICE_START_NAME/p'
	printf '\n# services that depend on %s:\n' "$1"
	wsc enumdepend "$1" 8192
}

win_verify() { # name image : check what the SCM has on record and that the binary exists
	local n=$1 raw=$2 exe="" up
	printf '  SCM record:\n'
	wsc qc "$n" 8192 | sed 's/^/  /'
	wsc qdescription "$n" 8192 | sed 's/^/  /'
	case $raw in
	\"*)
		exe=${raw#\"}
		exe=${exe%%\"*}
		;;
	*) exe=${raw%% *} ;;
	esac
	if [[ -z $exe ]]; then
		printf '\n  %sno image path on record.%s\n' "$YE" "$R"
		term_close "✖ $n: no image path" "$RE"
		return
	fi
	printf '\n  image: %s\n' "$exe"
	if command -v cygpath >/dev/null 2>&1; then
		up=$(cygpath -u "$exe" 2>/dev/null)
		if [[ -n $up && -e $up ]]; then
			printf '  %s✔ the binary exists%s\n' "$GR" "$R"
			term_close "✔ $n: binary ok" "$GR"
		else
			printf '  %s✖ the binary is missing: %s%s\n' "$RE" "$exe" "$R"
			term_close "✖ $n: binary missing" "$RE"
		fi
	else
		printf '  %s(cygpath is missing: the binary cannot be checked from here)%s\n' "$DI" "$R"
		term_close "SCM record shown" "$MU"
	fi
}

do_verify() { # T
	need_bk || return
	sel_svc || {
		not_here T "verify works on services"
		return
	}
	local i=$GI u=${V_UNIT[$GI]} p=${V_PATH[$GI]}
	case $BK in
	systemd)
		[[ -n $p ]] || {
			toast "$u has no unit file to verify" "$YE"
			return
		}
		term_open "Verify — ${u%.service}"
		if run_read sda verify "$p"; then
			printf '  %sno problems found.%s\n' "$GR" "$R"
			term_close "✔ ${u%.service}: unit file ok" "$GR"
		else
			term_close "✖ ${u%.service}: see the warnings" "$RE"
		fi
		;;
	openrc)
		term_open "Verify — $u"
		if run_read sh -n "$p"; then term_close "✔ $u: script syntax ok" "$GR"; else term_close "✖ $u: script has errors" "$RE"; fi
		;;
	launchd)
		[[ -n $p ]] || return
		term_open "Verify — $u"
		if run_read plutil -lint "$p"; then term_close "✔ $u: plist ok" "$GR"; else term_close "✖ $u: plist has errors" "$RE"; fi
		;;
	sysv)
		[[ -n $p ]] || {
			toast "$u has no init script to verify" "$YE"
			return
		}
		term_open "Verify — $u"
		local ok=1
		run_read sh -n "$p" || ok=0
		if [[ ! -x $p ]]; then
			printf '  %s%s is not executable (chmod +x fixes it).%s\n' "$YE" "$p" "$R"
			ok=0
		fi
		if ((ok)); then term_close "✔ $u: init script ok" "$GR"; else term_close "✖ $u: see the warnings" "$RE"; fi
		;;
	windows) win_verify "$u" "${V_EXTRA[$GI]}" ;;
	*) toast "verify is not available on $BK" "$YE" ;;
	esac
}

do_edit() { # e : an override that survives package updates
	need_bk || return
	writes_ok || return
	action_busy && return
	sel_svc || {
		not_here e "edit works on services"
		return
	}
	local i=$GI u=${V_UNIT[$GI]} a f
	pick_editor
	case $BK in
	systemd)
		[[ ${V_KIND[$i]} == tpl ]] && u=${V_UNIT[$i]}
		term_open "Override — ${u%.service}"
		printf '  %sOpens a drop-in (%s.d/override.conf). Lines you add win over the unit file;%s\n' "$DI" "$u" "$R"
		printf '  %sto replace a list setting such as ExecStart=, set it empty first.%s\n\n' "$DI" "$R"
		local -a ec=(env "SYSTEMD_EDITOR=$ED" systemctl)
		[[ $SCOPE == user ]] && ec+=(--user)
		ec+=(edit "$u")
		[[ $SCOPE == system ]] && ec=(as_root "${ec[@]}")
		if ! run_tty "${ec[@]}"; then
			term_close "✖ override not saved" "$RE"
			return
		fi
		printf '\n  %ssystemctl edit already ran daemon-reload.%s\n' "$DI" "$R"
		restart_after "$u"
		;;
	openrc)
		f=/etc/conf.d/$u
		term_open "Settings — $u"
		printf '  %s%s is read by the init script: set command_args, rc_need, … there,%s\n' "$DI" "$f" "$R"
		printf '  %sso the script itself stays as the package shipped it.%s\n\n' "$DI" "$R"
		edit_file "$f"
		case $? in
		1)
			term_close "$f unchanged"
			return
			;;
		2)
			term_close "✖ could not open $f" "$RE"
			return
			;;
		esac
		restart_after "$u"
		;;
	launchd)
		f=${V_PATH[$i]}
		if [[ -z $f || ${V_VEND[$i]} == 1 ]]; then
			toast "only your own launch agents can be edited here" "$YE"
			return
		fi
		term_open "Edit — $u"
		edit_file "$f"
		case $? in
		1)
			term_close "$u unchanged"
			return
			;;
		2)
			term_close "✖ could not open $f" "$RE"
			return
			;;
		esac
		run_read plutil -lint "$f" || {
			term_close "✖ the plist does not parse — not reloaded" "$RE"
			return
		}
		ask a "  Reload it now (bootout + bootstrap)? [Y/n] "
		if [[ $a != [nN]* ]]; then
			ld_domain
			run_shown launchctl bootout "$LDD/$u"
			run_shown launchctl bootstrap "$LDD" "$f"
		fi
		term_close "✔ $u saved" "$GR"
		;;
	sysv)
		f=${V_PATH[$i]}
		[[ -n $f ]] || {
			toast "no init script found for $u" "$YE"
			return
		}
		term_open "Edit — $u"
		printf '  %s%s%s\n' "$DI" "$f" "$R"
		if ((V_VEND[i])); then
			printf '  %sThis tool did not write this script: a package update may overwrite your change.%s\n' "$YE" "$R"
		fi
		printf '\n'
		edit_file "$f"
		case $? in
		1)
			term_close "$f unchanged"
			return
			;;
		2)
			term_close "✖ could not open $f" "$RE"
			return
			;;
		esac
		if ! run_read sh -n "$f"; then
			term_close "saved — but the init script has syntax errors" "$RE"
			return
		fi
		restart_after "$u"
		;;
	windows) win_edit "$u" ;;
	*) toast "edit is not available on $BK — b changes the start type" "$YE" ;;
	esac
}

up_after() { # unit seconds -> UP_SUB ; 1 = since its restart it failed, or systemd had to start it again
	local i s n
	# The count may be above 0 here: systemd keeps it when the restart came between a crash and its own.
	n=$(sd show -p NRestarts -- "$1" 2>/dev/null)
	for ((i = 0; i < $2; i++)); do
		sleep 1
		s=$'\n'$(sd show -p ActiveState -p SubState -p NRestarts -- "$1" 2>/dev/null)$'\n'
		UP_SUB=${s##*$'\n'SubState=} UP_SUB=${UP_SUB%%$'\n'*}
		[[ $UP_SUB != auto-restart && $s != *$'\n'ActiveState=failed$'\n'* ]] || return 1
		[[ -z $n || $s == *$'\n'"$n"$'\n'* ]] || return 1
	done
}
restart_after() { # unit (open terminal) : offer the restart that applies a change
	local a u=$1
	ask a "  Restart ${u%.service} to apply it? [y/N] "
	if [[ $a == [yY]* ]]; then
		if run_verb restart "$u" -1; then
			if [[ $BK == systemd && -z $GATE ]] && ! up_after "$u" 2; then
				show_status "$u"
				term_close "✖ saved, but ${u%.service} does not stay up: see its log (L)" "$RE"
				return
			fi
			show_status "$u"
			term_close "✔ ${u%.service} saved and restarted" "$GR"
		else
			term_close "saved — restart failed or was cancelled" "$RE"
		fi
		return
	fi
	term_close "✔ ${u%.service} saved (applies on the next restart)" "$GR"
}

do_edit_full() { # E : systemctl edit --full (systemd only)
	need_bk || return
	writes_ok || return
	action_busy && return
	sel_svc || {
		not_here E "full edit works on services"
		return
	}
	[[ $BK == systemd ]] || {
		toast "full unit edit is a systemd feature — e edits the override" "$YE"
		return
	}
	local u=${V_UNIT[$GI]}
	pick_editor
	term_open "Edit the full unit — ${u%.service}"
	if ((V_VEND[GI])); then
		printf '  %sThis copies the vendor unit to /etc/systemd/system and edits the copy:%s\n' "$YE" "$R"
		printf '  %spackage updates to the unit will no longer apply. e (override) is usually better.%s\n\n' "$YE" "$R"
	fi
	confirm_yes "  Edit the full unit? [y/N] " || {
		term_close "cancelled"
		return
	}
	local -a ec=(env "SYSTEMD_EDITOR=$ED" systemctl)
	[[ $SCOPE == user ]] && ec+=(--user)
	ec+=(edit --full "$u")
	[[ $SCOPE == system ]] && ec=(as_root "${ec[@]}")
	run_tty "${ec[@]}" || {
		term_close "✖ not saved" "$RE"
		return
	}
	printf '\n  %ssystemctl edit already ran daemon-reload.%s\n' "$DI" "$R"
	restart_after "$u"
}

do_scope() { # S : system <-> user scope
	need_bk || return
	action_busy && return
	case $BK in systemd | launchd) ;; *)
		bk_label
		toast "$BKL has one scope only" "$YE"
		return
		;;
	esac
	if [[ $SCOPE == system ]]; then SCOPE=user; else SCOPE=system; fi
	SEL=0
	OFF=0
	SEL_MEM=(0 0 0 0 0)
	start_scan "scope: $SCOPE services"
}

do_menu() { # Enter on a service : status, then an actions menu
	need_bk || return
	action_busy && return
	sel_svc || return
	local i=$GI u=${V_UNIT[$GI]} a rc
	if [[ ${V_KIND[$i]} == tpl ]]; then
		writes_ok || return
		tpl_start "$i"
		return
	fi
	term_open "${V_NAME[$i]}"
	case $BK in
	systemd) run_read sd status --no-pager -n 10 -l "$u" ;;
	openrc) run_read rc-service "$u" status ;;
	launchd)
		ld_domain
		launchctl print "$LDD/$u" 2>&1 | sed -n '1,25p'
		;;
	windows) run_read wsc queryex "$u" ;;
	sysv) run_read service "$u" status ;;
	esac
	while :; do
		printf '\n'
		ask a "  s start · x stop · r restart · l reload · b boot on/off · g logs · v view · Enter back: "
		rc=0
		case $a in
		"") break ;;
		s) run_verb start "$u" "$i" || rc=1 ;;
		x) run_verb stop "$u" "$i" || rc=1 ;;
		r) run_verb restart "$u" "$i" || rc=1 ;;
		l)
			if [[ $BK == windows || $BK == launchd ]]; then
				printf '  %sno reload on %s — use restart.%s\n' "$YE" "$BK" "$R"
				continue
			fi
			run_verb reload "$u" "$i" || rc=1
			;;
		b)
			if [[ $BK == windows ]]; then
				printf '  %suse A on the list to pick the start type.%s\n' "$YE" "$R"
				continue
			fi
			case ${V_BOOT[$i]} in
			enabled) run_verb disable "$u" "$i" || rc=1 ;;
			masked | static) printf '  %s%s: no boot switch (M unmasks a masked unit).%s\n' "$YE" "${V_BOOT[$i]}" "$R" ;;
			*) run_verb enable "$u" "$i" || rc=1 ;;
			esac
			;;
		g)
			case $BK in
			systemd) svc_journal "$u" ;;
			windows) page win_events "$u" "${V_DESC[$i]}" ;;
			openrc | sysv) svc_logfile "$u" ;;
			*) printf '  %suse L on the list for the logs.%s\n' "$DI" "$R" ;;
			esac
			continue
			;;
		v)
			case $BK in
			systemd) page sd cat "$u" ;;
			openrc) page view_openrc "$u" ;;
			launchd) page view_launchd "$u" "${V_PATH[$i]}" ;;
			windows) page view_windows "$u" ;;
			sysv)
				if [[ -n ${V_PATH[$i]} ]]; then page r_root "${V_PATH[$i]}" cat "${V_PATH[$i]}"; else printf '  %sno init script found.%s\n' "$YE" "$R"; fi
				;;
			esac
			continue
			;;
		*)
			printf '  %s"%s" is not one of the letters above.%s\n' "$YE" "$a" "$R"
			continue
			;;
		esac
		((rc)) && printf '  %sthat did not work (see above).%s\n' "$RE" "$R"
		show_status "$u"
	done
	term_close "" ""
}

do_timer_now() { # Enter on a timer : run its service now
	need_bk || return
	writes_ok || return
	action_busy && return
	sel_gi || return
	local t=${T_TRIG[$GI]%% *}
	[[ -n $t ]] || {
		toast "${T_NAME[$GI]} triggers nothing" "$YE"
		return
	}
	if ! svc_cmd start "$t"; then
		toast "run now is not available on $BK" "$YE"
		return
	fi
	if [[ $BK == launchd ]]; then
		ld_domain
		SC=(launchctl kickstart "$LDD/$t")
		[[ $SCOPE == system ]] && SC=(as_root "${SC[@]}")
	fi
	if ((NR == 0)) || [[ -z $SUDO ]]; then
		quick "running ${t%.service}…" "${t%.service} ran" "${SC[@]}"
		return
	fi
	term_open "Run now — $t"
	if run_shown "${SC[@]}"; then term_close "✔ ${t%.service} started" "$GR"; else term_close "✖ ${t%.service} failed" "$RE"; fi
}

do_chain() { # Enter on the boot sheet
	sel_gi || return
	page sda critical-chain --no-pager "${A_UNIT[$GI]}"
}

# --- What a service may use, what it gets, why it restarts (systemd) ----------------
# Drop-ins of this tool have names of their own, so `systemctl edit` (override.conf,
# read after them) always has the last word and ours can be taken away again.
need_sd() { # key what : 0 on a systemd service row (-> GI, u); else a toast
	need_bk || return 1
	action_busy && return 1
	sel_svc || {
		not_here "$1" "$2 works on services"
		return 1
	}
	u=${V_UNIT[$GI]}
	if [[ $BK != systemd ]]; then
		toast "$2: systemd only" "$YE"
		return 1
	elif [[ ${V_KIND[$GI]} == tpl ]]; then
		toast "$u is a template: pick one of its instances" "$YE"
		return 1
	fi
}

jc_set() { # -> JC, journalctl for this scope, as root when that shows more
	JC=(jctl)
	[[ $SCOPE == system && -n $SUDO ]] && JC=(as_root journalctl)
	return 0
}
jc_open() { # asks for the password here, where it can be typed
	jc_set
	[[ ${JC[0]} != as_root ]] || as_root journalctl -n 0 -q >/dev/null || {
		printf '  %snot opened, it needs root%s\n' "$YE" "$R"
		return 1
	}
}

drop_file() { # unit name -> DF, and WF_DIR for the copies of that unit's files
	local d=/etc/systemd/system
	[[ $SCOPE == user ]] && d=$HOME/.config/systemd/user
	DF=$d/$1.d/50-toolbox-$2.conf
	WF_DIR=$SVC_BACKUPS/$1
}
drop_may() { # 1 = root must not write there (said)
	if [[ $SCOPE == user ]] || wf_may "$DF"; then return 0; fi
	toast "$WF_WHY" "$RE"
	return 1
}
drop_show() { # old new-file : what changes
	printf '  %s%s%s\n' "$B" "$DF" "$R"
	bg_dir && printf '%s' "$1" >"$BG_DIR/drop.old" && wf_diff "$BG_DIR/drop.old" "$2"
}
drop_put() { # new-file old-text : write DF, unless somebody else did since it was read
	wf_get "$DF" || return 1
	if [[ $WF_OLD != "$2" ]]; then
		printf '  %s✖ %s changed meanwhile: nothing was written%s\n' "$RE" "$DF" "$R"
		return 1
	fi
	[[ $SCOPE != user || -d ${DF%/*} ]] || run_shown mkdir -p "${DF%/*}" || return 1
	wf_put "$1" "$DF"
}
drop_rm() { { [[ -n $GATE ]] || wf_save "$DF"; } && wf_rm "$DF"; }
sd_reload() {
	if [[ $SCOPE == system ]]; then run_shown as_root systemctl daemon-reload; else run_shown sd daemon-reload; fi
}

# Resource limits (m) ------------------------------------------------------------
size_kb() { # 512M | 2G | 1048576 -> SKB, "" for a share or no limit
	local n=${1%[KMGT]}
	SKB=""
	[[ $n =~ ^[0-9]{1,12}$ ]] || return 0
	n=$((10#$n))
	case $1 in *K) SKB=$n ;; *M) SKB=$((n * 1024)) ;; *G) SKB=$((n * 1048576)) ;; *T) SKB=$((n * 1073741824)) ;; *) SKB=$((n / 1024)) ;; esac
}
lim_read() { # unit -> LM_* : what is in force and in use
	local l k v t0="" t1=""
	LM_MAX="" LM_HIGH="" LM_CPU="" LM_TMAX="" LM_NF="" LM_NFS="" LM_MEM="" LM_PEAK="" LM_TASKS="" LM_PID="" LM_USE="" LM_FD=""
	while IFS= read -r l; do
		k=${l%%=*} v=${l#*=}
		[[ $v == infinity || $v == 18446744073709551615 || $v == "[not set]" ]] && v=""
		case $k in
		MemoryMax) LM_MAX=$v ;;
		MemoryHigh) LM_HIGH=$v ;;
		CPUQuotaPerSecUSec) LM_CPU=$v ;;
		TasksMax) LM_TMAX=$v ;;
		LimitNOFILE) LM_NF=$v ;;
		LimitNOFILESoft) LM_NFS=$v ;;
		MemoryCurrent) LM_MEM=$v ;;
		MemoryPeak) LM_PEAK=$v ;;
		TasksCurrent) LM_TASKS=$v ;;
		CPUUsageNSec) t0=$v ;;
		MainPID) LM_PID=${v#0} ;;
		esac
	done < <(sd show -p MemoryMax,MemoryHigh,CPUQuotaPerSecUSec,TasksMax,LimitNOFILE,LimitNOFILESoft,MemoryCurrent,MemoryPeak,TasksCurrent,CPUUsageNSec,MainPID -- "$1" 2>/dev/null)
	if [[ -n $LM_CPU ]]; then # "500ms" of each second
		dur_ms "$LM_CPU"
		LM_CPU=$((DM / 10))%
	fi
	[[ -n $LM_PID && -z ${2:-} ]] || return 0
	if [[ $t0 =~ ^[0-9]{1,18}$ ]]; then
		sleep 1
		t1=$(sd show -p CPUUsageNSec -- "$1" 2>/dev/null)
		t1=${t1#*=}
		[[ $t1 =~ ^[0-9]{1,18}$ ]] && LM_USE=$(((t1 - t0) / 10000000))%
	fi
	LM_FD=$(r_root "/proc/$LM_PID/fd" ls "/proc/$LM_PID/fd" 2>/dev/null | wc -l)
	LM_FD=${LM_FD//[!0-9]/}
	[[ $LM_FD != 0 ]] || LM_FD=""
}
lim_size() { # bytes -> LS
	LS=none
	[[ $1 =~ ^[0-9]{1,18}$ ]] || return 0
	kb_human $(($1 / 1024))
	LS=$KBH
}
lim_check() {
	local k hi=""
	for k in l_max l_high; do
		[[ -z ${!k} || ${!k} =~ ^([1-9][0-9]{0,11}[KMGT]?|[1-9][0-9]?%|100%|infinity)$ ]] || {
			form_bad "$k" "a size such as 512M or 2G, a share such as 40%, or infinity"
			return 1
		}
		size_kb "${!k}"
		if [[ -n $SKB ]] && ((SKB < 1024)); then
			form_bad "$k" "less than 1M stops every service: did you mean ${!k}M?"
			return 1
		fi
		[[ $k == l_max ]] && hi=$SKB
	done
	if [[ -n $hi && -n $SKB ]] && ((SKB > hi)); then
		form_bad l_high "it must be below the hard limit ($l_max)"
		return 1
	fi
	[[ -z $l_cpu || $l_cpu =~ ^[1-9][0-9]{0,5}%$ ]] || {
		form_bad l_cpu "a share such as 50% (200% = two whole CPUs)"
		return 1
	}
	[[ -z $l_tasks || $l_tasks =~ ^([1-9][0-9]{0,8}|[1-9][0-9]?%|infinity)$ ]] || {
		form_bad l_tasks "a number, a share such as 10%, or infinity"
		return 1
	}
	[[ -z $l_files || $l_files =~ ^([1-9][0-9]{0,8}(:[1-9][0-9]{0,8})?|infinity)$ ]] || {
		form_bad l_files "a number, or soft:hard such as 1024:65536"
		return 1
	}
	if [[ $l_files == *:* ]] && ((${l_files%:*} > ${l_files#*:})); then
		form_bad l_files "the first number (soft) must not be above the second (hard)"
		return 1
	fi
	return 0
}
lim_text() { # the drop-in ; nothing at all when every field is empty
	[[ -n $l_max$l_high$l_cpu$l_tasks$l_files ]] || return 0
	printf '# Resource limits set with the toolbox (services tool, key m).\n[Service]\n'
	[[ -z $l_max ]] || printf 'MemoryMax=%s\n' "$l_max"
	[[ -z $l_high ]] || printf 'MemoryHigh=%s\n' "$l_high"
	[[ -z $l_cpu ]] || printf 'CPUQuota=%s\n' "$l_cpu"
	[[ -z $l_tasks ]] || printf 'TasksMax=%s\n' "$l_tasks"
	[[ -z $l_files ]] || printf 'LimitNOFILE=%s\n' "$l_files"
}
do_limits() { # m
	local u l old l_max="" l_high="" l_cpu="" l_tasks="" l_files="" of="" n f run=0
	need_sd m "resource limits" && writes_ok || return
	drop_file "$u" limits
	drop_may || return
	[[ ${V_ACT[$GI]} == active ]] && run=1
	term_open "Resource limits — ${u%.service}"
	if ! wf_get "$DF"; then
		term_close "nothing changed" "$RE"
		return
	fi
	old=$WF_OLD
	while IFS= read -r l; do
		case $l in
		MemoryMax=*) l_max=${l#*=} ;;
		MemoryHigh=*) l_high=${l#*=} ;;
		CPUQuota=*) l_cpu=${l#*=} ;;
		TasksMax=*) l_tasks=${l#*=} ;;
		LimitNOFILE=*) l_files=${l#*=} of=$l_files ;;
		esac
	done <<<"$old"
	lim_read "$u"
	form_new
	lim_size "$LM_MEM"
	n=$LS
	lim_size "$LM_PEAK"
	[[ -z $LM_PEAK ]] || n+=" (at most $LS since it started)"
	((run)) || n="not running"
	lim_size "$LM_MAX"
	f=$LS
	lim_size "$LM_HIGH"
	form_note "memory: $n · hard limit now $f, soft $LS"
	form_note "CPU: ${LM_USE:-not measured} of one CPU · limit now ${LM_CPU:-none}"
	form_note "tasks: ${LM_TASKS:--} · limit now ${LM_TMAX:-none}"
	form_note "open files: ${LM_FD:--} in the main process · limit now ${LM_NFS:-none}, which it may raise to ${LM_NF:-none}"
	form_note "An empty field is not set here: the unit's own value or the system default counts."
	form_add l_max "memory, hard" text "$l_max" "512M, 2G or 40% — above it the service is killed"
	form_add l_high "memory, soft" text "$l_high" "above it the service is slowed down"
	form_add l_cpu "CPU" text "$l_cpu" "50% = half of one CPU, 200% = two CPUs"
	form_add l_tasks "tasks" text "$l_tasks" "processes and threads together"
	form_add l_files "open files" text "$l_files" "a number, or soft:hard"
	form_run Continue lim_check || {
		term_close "limits unchanged"
		return
	}
	if ! wf_new < <(lim_text); then
		term_close "nothing changed" "$RE"
		return
	fi
	if [[ $(<"$TMPF") == "${old%$'\n'}" ]]; then
		rm -f -- "$TMPF"
		term_close "limits unchanged"
		return
	fi
	drop_show "$old" "$TMPF"
	size_kb "$l_max"
	if [[ -n $SKB && $LM_MEM =~ ^[0-9]{1,18}$ ]] && ((SKB < LM_MEM / 1024)); then
		lim_size "$LM_MEM"
		printf '  %sIt uses %s now, more than the hard limit %s: the kernel may kill it at once.%s\n\n' "$YE" "$LS" "$l_max" "$R"
	fi
	if [[ $l_tasks =~ ^[0-9]+$ && $LM_TASKS =~ ^[0-9]+$ ]] && ((l_tasks < LM_TASKS)); then
		printf '  %sIt has %s tasks now, more than %s: it cannot start new ones.%s\n\n' "$YE" "$LM_TASKS" "$l_tasks" "$R"
	fi
	n="Write it?"
	[[ -s $TMPF ]] || n="Every field is empty. Remove the file?"
	if ! confirm_yes "  $n [y/N] "; then
		rm -f -- "$TMPF"
		term_close "limits unchanged"
		return
	fi
	if [[ -s $TMPF ]]; then drop_put "$TMPF" "$old"; else drop_rm; fi
	n=$?
	rm -f -- "$TMPF"
	if ((n)); then
		term_close "✖ nothing was written" "$RE"
		return
	elif ! sd_reload; then
		term_close "✖ written, but systemd did not read it again" "$RE"
		return
	fi
	if [[ -n $GATE ]]; then
		term_close
		return
	fi
	lim_read "$u" quick
	lim_won "$l_max" "$LM_MAX" MemoryMax
	lim_won "$l_high" "$LM_HIGH" MemoryHigh
	[[ -z $l_cpu || $l_cpu == "$LM_CPU" ]] || lim_lost CPUQuota "${LM_CPU:-none}"
	[[ ! $l_tasks =~ ^[0-9]+$ || $l_tasks == "$LM_TMAX" ]] || lim_lost TasksMax "${LM_TMAX:-none}"
	[[ -z $l_files || $l_files == infinity || ${l_files#*:} == "$LM_NF" ]] || lim_lost LimitNOFILE "${LM_NF:-none}"
	if ((!run)); then
		term_close "✔ limits saved: they count from the next start" "$GR"
	elif [[ $of == "$l_files" ]]; then
		printf '  Memory, CPU and tasks are limited from now on: no restart is needed.\n'
		show_status "$u"
		term_close "✔ limits of ${u%.service} are in force" "$GR"
	else
		printf '  Memory, CPU and tasks are limited from now on; the open files only after a restart.\n'
		restart_after "$u"
	fi
}
lim_won() { # wanted in-force name : compared when both are sizes
	size_kb "$1"
	[[ -z $SKB || ($2 =~ ^[0-9]{1,18}$ && $SKB == $(($2 / 1024))) ]] && return 0
	lim_size "$2"
	lim_lost "$3" "$LS"
}
lim_lost() { # name in-force
	printf '  %s%s is %s, not what you asked for: a later drop-in sets it too (v shows them all).%s\n' "$YE" "$1" "$2" "$R"
}

# Why it restarted (H) --------------------------------------------------------------
# stdin: what systemd itself logged about one unit (short-iso) -> newest first
# "time  what  why". A failure waits for the next line, which tells what came of it.
# The start of a unit without a "Scheduled restart job" before it was asked for.
RST_AWK='
function put(what, why) { ev[++n] = sprintf("%s  %-22s %s", ts, what, why) }
function flush(   now) { # a failure or an end that nothing followed, at its own time
	if (why != "" && (bad || ended)) { now = ts; ts = at_end; put(bad ? "failed" : "ended", why); ts = now }
	why = ""; bad = ended = 0
}
function secs(t) { return substr(t, 12, 2) * 3600 + substr(t, 15, 2) * 60 + substr(t, 18, 2) }
/^-- Boot / { flush(); auto = stopt = 0; boot = 1; next }
!/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T/ { next }
{
	gsub(/[[:cntrl:]]/, "?")
	ts = substr($1, 1, 10) " " substr($1, 12, 8)
	m = $0
	sub(/^[^ ]+ [^ ]+ [^ ]+: /, "", m)
}
m ~ /killed by the OOM killer/ { oom = 1; next }
m ~ /: Watchdog timeout/ { dog = 1; next }
m ~ / timed out\. / { slow = 1; next }
m ~ /: Sent signal SIG[A-Z0-9]+ to / { s = m; sub(/.*Sent signal /, "", s); sub(/ .*/, "", s); hand = s; next }
m ~ /(Main|Control) process exited, code=/ {
	c = m; sub(/.*code=/, "", c); sub(/,.*/, "", c)
	s = m; sub(/.*status=/, "", s)
	k = s; sub(/\/.*/, "", k); sub(/^[^\/]*\/?/, "", s)
	if (c == "exited") why = k == 0 ? "by itself, without an error" : "exit code " k (s == "" || s == "n/a" ? "" : " (" s ")")
	else why = (c == "dumped" ? "crashed with SIG" : "killed by SIG") s (c == "dumped" ? ", core dumped" : "")
	if (m ~ /Control process/) why = "a command around the main one: " why
	next
}
m ~ /: Deactivated successfully|: Succeeded/ {
	if (why == "") why = "by itself, without an error"
	ended = !stopt; at_end = ts
	next
}
m ~ /: Failed with result / {
	r = m; sub(/.*Failed with result ./, "", r); sub(/[^a-z-]*$/, "", r)
	if (gave) { gave = 0; next }
	if (oom || r == "oom-kill") why = "out of memory: the kernel killed it"
	else if (dog || r == "watchdog") why = "it stopped answering (watchdog)"
	else if (slow || r == "timeout") why = "it took too long to start or stop"
	else if (hand != "") why = "killed with systemctl kill (" hand ")"
	else if (why == "") why = r
	oom = dog = slow = 0; hand = ""; bad = 1; at_end = ts
	next
}
m ~ /: Scheduled restart job/ {
	c = m; sub(/.*counter is at /, "", c); sub(/[^0-9].*/, "", c)
	if (why == "") why = "no reason in the journal"
	put("restarted by systemd", why (c == "" ? "" : "   (no. " c " in a row)"))
	cnt[why]++; total++; auto = 1; why = ""; bad = ended = 0; oom = dog = slow = 0; hand = ""
	next
}
m ~ /: Start request repeated too quickly/ { why = ""; bad = ended = 0; auto = 0; gave = 1; put("gave up", "too many restarts in a short time"); next }
m ~ /^Starting / { flush(); next }
m ~ /^Stopping / { flush(); stopt = 1; next }
m ~ /^Stopped / {
	if (auto) next
	if (stopt) { at = secs($1); day = substr($1, 1, 10); put("stopped", "asked for"); stopt = 0; was = n }
	why = ""; bad = ended = 0
	next
}
m ~ /^(Started|Finished) / {
	if (auto) { auto = 0; next }
	if (m ~ /^Finished/) { why = ""; ended = 0 }
	flush()
	if (was && was == n && day == substr($1, 1, 10) && secs($1) - at <= 5) { n--; put("restarted", "asked for") }
	else put(m ~ /^Finished/ ? "ran to its end" : "started", boot ? "when the system started" : "asked for, or needed by another unit")
	boot = was = 0
	next
}
m ~ /^Failed to start / { auto = 0; next }
END {
	flush()
	if (!n) { print "The journal has no start, stop or restart of this service."; exit }
	if (total) {
		printf "%d restart%s by systemd:", total, total == 1 ? "" : "s"
		for (k in cnt) printf "  %d x %s", cnt[k], k
		print ""
	} else print "systemd never had to restart it in this part of the journal."
	print ""
	for (i = n; i > 0 && i > n - max; i--) print ev[i]
	if (n > max) printf "\n(the newest %d of %d)\n", max, n
}'
svc_restarts() { # unit ; JC is set
	local -a own=(_PID=1) # what systemd says, not what the service prints
	[[ $SCOPE == user ]] && own=(-t systemd)
	"${JC[@]}" -u "$1" "${own[@]}" -n 5000 -o short-iso --no-pager 2>/dev/null | LC_ALL=C awk -v max=100 "$RST_AWK"
}
do_restarts() { # H
	local u
	if [[ $BK == windows ]] && sel_svc; then
		action_busy && return
		u=${V_UNIT[$GI]}
		term_open "Stops and restarts — $u"
		page win_events "$u" "${V_DESC[$GI]}" "$WIN_STOPS"
		term_close
		return
	fi
	need_sd H "restart history" || return
	term_open "Stops and restarts — ${u%.service}"
	jc_open && page svc_restarts "$u"
	term_close
}

# The log of one boot, since a time, by priority (f) ----------------------------------
logq_check() {
	[[ -z $q_boot || $q_boot =~ ^-?[0-9]{1,4}$ ]] || {
		form_bad q_boot "a number: 0 is this start, -1 the one before"
		return 1
	}
	[[ -z $q_since || $(journalctl --since="$q_since" -n 0 -q 2>&1) != *"arse timestamp"* ]] || {
		form_bad q_since "not a time: try 1 hour ago, yesterday or 2027-01-31 14:00"
		return 1
	}
}
do_log_query() { # f
	local u q_boot="" q_since="" q_prio=""
	local -a a=()
	need_bk || return
	action_busy && return
	log_unit || {
		not_here f "logs work on services, timers and sockets"
		return
	}
	[[ $BK == systemd ]] || {
		toast "only the systemd journal can be asked this way — L shows the log" "$YE"
		return
	}
	u=$LU
	term_open "Log by time — ${u%.service}"
	form_new
	form_add q_boot "system start" text "" "0 = this one, -1 = the one before; empty = all"
	form_add q_since since text "" "1 hour ago, yesterday, 2027-01-31 14:00; empty = all"
	form_add q_prio "how bad" pick all "" "all|err|warning|notice|info"
	form_note "err and warning also show what is worse."
	form_run Show logq_check || {
		term_close
		return
	}
	jc_open || {
		term_close
		return
	}
	if [[ -n $q_boot ]]; then
		if ! "${JC[@]}" --boot="$q_boot" -n 0 -q >/dev/null 2>&1; then
			printf '  %sThe journal has no start %s. It has:%s\n\n' "$YE" "$q_boot" "$R"
			"${JC[@]}" --list-boots --no-pager 2>/dev/null | tail -n 10 | sed 's/^/  /'
			printf '\n  Without the folder /var/log/journal (or Storage=persistent in journald.conf)\n  the journal is lost at every start.\n'
			term_close
			return
		fi
		a+=("--boot=$q_boot")
	fi
	[[ $q_prio == all ]] || a+=(-p "$q_prio")
	if [[ -n $q_since ]]; then # --since cannot be combined with the viewer's cursors
		PAGE_END=1 page "${JC[@]}" -u "$u" ${a[@]+"${a[@]}"} --since="$q_since" -o short-iso --no-pager
	elif [[ -z $("${JC[@]}" -u "$u" ${a[@]+"${a[@]}"} -n 1 -q --no-pager 2>/dev/null) ]]; then
		printf '  nothing in the journal matches.\n'
	else
		PB_FOLLOW=("${JC[@]}" -u "$u" ${a[@]+"${a[@]}"} -n 50 -f --no-pager)
		page_journal "${JC[@]}" --no-pager -q -o short-iso -u "$u" ${a[@]+"${a[@]}"}
	fi
	term_close
}

# Environment (V) --------------------------------------------------------------------
env_mask() { # name value -> EM, *** when the name or the value looks like a secret
	local LC_ALL=C
	EM='***'
	act_mask "$1=x" # the toolbox's own rule (lib/tui.sh), asked about the name alone
	case $ACT_AM$1 in *'***'* | *[Kk][Ee][Yy]* | *[Ss][Aa][Ll][Tt]* | *[Dd][Ss][Nn]*) return 0 ;; esac
	# A long random word: letters and digits, no path and no host name.
	if [[ $2 =~ ^[A-Za-z0-9+/=_-]{20,}$ && $2 == *[0-9]* && $2 == *[A-Za-z]* && $2 != /* || $2 == eyJ*.* ]]; then return 0; fi
	act_mask "$1=$2"
	EM=${ACT_AM#"$1="}
}
# A property of systemctl show: words in shell quotes -> one NAME=value per line.
ENV_AWK='{
	s = s (NR > 1 ? "\n" : "") $0
}
END {
	n = length(s); q = ""; w = ""; on = 0
	for (i = 1; i <= n; i++) {
		c = substr(s, i, 1)
		if (c == "\\" && q != "\047") { i++; c = substr(s, i, 1); w = w (c == "n" ? "\\n" : c); on = 1; continue }
		if (q != "") { if (c == q) q = ""; else w = w c; continue }
		if (c == "$" && !on && substr(s, i + 1, 1) == "\047") continue
		if (c == "\"" || c == "\047") { q = c; on = 1; continue }
		if (c == " " || c == "\n") { if (on) print w; w = ""; on = 0; continue }
		w = w c; on = 1
	}
	if (on && q == "") print w
}'
env_lines() { # stdin: an env file -> EF_N EF_V (names, values), EF_BAD (lines systemd leaves out)
	local l n v k=0
	EF_N=() EF_V=() EF_BAD=""
	while IFS= read -r l || [[ -n $l ]]; do
		k=$((k + 1))
		l=${l#"${l%%[![:space:]]*}"}
		l=${l%$'\r'}
		case $l in "" | \#* | \;*) continue ;; esac
		n=${l%%=*} v=${l#*=}
		n=${n%"${n##*[![:space:]]}"}
		if [[ $l != *=* || ! $n =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
			EF_BAD+="${EF_BAD:+, }$k"
			continue
		fi
		v=${v#"${v%%[![:space:]]*}"}
		v=${v%"${v##*[![:space:]]}"}
		case $v in \"*\" | \'*\') v=${v:1:${#v}-2} ;; esac
		EF_N+=("$n") EF_V+=("$v")
	done
}
env_read() { # unit -> EV_UNIT (lines), EV_FILE (paths), EV_OPT (1 = may be missing), EV_PID
	local l
	EV_UNIT="" EV_FILE=() EV_OPT=() EV_PID=""
	while IFS= read -r l; do
		case $l in
		EnvironmentFiles=?*)
			l=${l#*=}
			EV_FILE+=("${l% (ignore_errors=*}")
			if [[ $l == *"ignore_errors=yes)" ]]; then EV_OPT+=(1); else EV_OPT+=(0); fi
			;;
		MainPID=*) EV_PID=${l#MainPID=} EV_PID=${EV_PID#0} ;;
		esac
	done < <(sd show -p EnvironmentFiles -p MainPID -- "$1" 2>/dev/null)
	EV_UNIT=$(sd show -p Environment -- "$1" 2>/dev/null)
	EV_UNIT=$(awk "$ENV_AWK" <<<"${EV_UNIT#Environment=}")
}
env_text() { # unit ; env_read was called
	local l n v i k note live="" odd=""
	local -a pn=() pv=()
	printf '*** stands for a value that looks like a secret.\n'
	if [[ -n $EV_PID ]]; then
		printf '\n# What the running process got when it started (pid %s)\n' "$EV_PID"
		while IFS= read -r -d '' l; do
			# nginx, sshd and others write their title over this block: then it says nothing.
			[[ $l == *=* && ${l%%=*} =~ ^[A-Za-z_][A-Za-z0-9_.-]*$ ]] || {
				odd=1
				break
			}
			pn+=("${l%%=*}") pv+=("${l#*=}")
			env_mask "${l%%=*}" "${l#*=}"
			printf '  %s=%s\n' "${l%%=*}" "$EM"
			live=1
		done < <(r_root "/proc/$EV_PID/environ" cat "/proc/$EV_PID/environ" 2>/dev/null)
		if [[ -n $odd ]]; then
			printf '  (the process has overwritten it)\n'
			live=""
		elif [[ -z $live ]]; then printf '  (cannot be read)\n'; fi
	else printf '\n# It is not running: this is what the next start would give it.\n'; fi
	printf '\n# Set in the unit (Environment=)\n'
	[[ -n $EV_UNIT ]] || printf '  (nothing)\n'
	while IFS= read -r l; do
		[[ $l == *=* ]] || continue
		env_mask "${l%%=*}" "${l#*=}"
		printf '  %s=%s\n' "${l%%=*}" "$EM"
	done <<<"$EV_UNIT"
	for ((i = 0; i < ${#EV_FILE[@]}; i++)); do
		printf '\n# From the file %s\n' "${EV_FILE[i]}"
		if [[ ${EV_FILE[i]} == *[*?[]* ]]; then
			printf '  (a pattern: several files)\n'
			continue
		elif ! wf_there "${EV_FILE[i]}"; then
			if ((EV_OPT[i])); then printf '  (not there; the unit allows that)\n'; else printf '  (NOT THERE: the service cannot start)\n'; fi
			continue
		fi
		env_lines < <(r_root "${EV_FILE[i]}" cat -- "${EV_FILE[i]}" 2>/dev/null)
		((${#EF_N[@]})) || printf '  (no variable in it)\n'
		for ((k = 0; k < ${#EF_N[@]}; k++)); do
			n=${EF_N[k]} v=${EF_V[k]} note=""
			if [[ -n $live && $v != *\\* ]]; then
				note="   <- not in the running process: it needs a restart"
				for ((l = 0; l < ${#pn[@]}; l++)); do
					[[ ${pn[l]} == "$n" ]] || continue
					note=""
					[[ ${pv[l]} == "$v" ]] || note="   <- the running process has another value"
				done
			fi
			env_mask "$n" "$v"
			printf '  %s=%s%s\n' "$n" "$EM" "$note"
		done
		[[ -z $EF_BAD ]] || printf '  (systemd does not understand line %s)\n' "$EF_BAD"
	done
}
env_names() { # old-text new-text : what changes, by name only
	local i k s
	local -a on=() ov=()
	env_lines <<<"$1"
	on=(${EF_N[@]+"${EF_N[@]}"}) ov=(${EF_V[@]+"${EF_V[@]}"})
	env_lines <<<"$2"
	printf '\n'
	for ((i = 0; i < ${#EF_N[@]}; i++)); do
		s="+ ${EF_N[i]} (new)"
		for ((k = 0; k < ${#on[@]}; k++)); do
			[[ ${on[k]} == "${EF_N[i]}" ]] || continue
			s=""
			[[ ${ov[k]} == "${EF_V[i]}" ]] || s="~ ${EF_N[i]} (another value)"
		done
		[[ -z $s ]] || printf '  %s%s%s\n' "$GR" "$s" "$R"
	done
	for ((k = 0; k < ${#on[@]}; k++)); do
		s=1
		for ((i = 0; i < ${#EF_N[@]}; i++)); do [[ ${EF_N[i]} == "${on[k]}" ]] && s=""; done
		[[ -z $s ]] || printf '  %s- %s (gone)%s\n' "$RE" "${on[k]}" "$R"
	done
	[[ -z $EF_BAD ]] || printf '  %ssystemd does not understand line %s and leaves it out%s\n' "$YE" "$EF_BAD" "$R"
	printf '\n'
}
do_env() { # V
	local u f="" i a
	local -a e=()
	need_sd V environment || return
	term_open "Environment — ${u%.service}"
	env_read "$u"
	page env_text "$u"
	for ((i = 0; i < ${#EV_FILE[@]}; i++)); do
		[[ ${EV_FILE[i]} != *[*?[]* ]] && wf_there "${EV_FILE[i]}" && e+=("${EV_FILE[i]}")
	done
	if ((${#e[@]} == 0)); then
		term_close "" ""
		return
	fi
	printf '\n'
	for ((i = 0; i < ${#e[@]}; i++)); do
		ctl_clean a "${e[i]}"
		printf '  %s  %s\n' "$((i + 1))" "$a"
	done
	printf '\n'
	ask a "  A number edits that file, Enter goes back: "
	[[ $a =~ ^[1-9][0-9]?$ ]] && ((a <= ${#e[@]})) && f=${e[a - 1]}
	if [[ -n $f ]] && writes_ok; then env_edit "$u" "$f"; else
		TERM_NOWAIT=1
		term_close "" ""
	fi
}
env_edit() { # unit file (open terminal) : in a copy, with a backup, the mode kept
	local u=$1 f=$2 t old new
	if [[ -n $GATE ]]; then
		gate "edit $f"
		term_close
		return
	fi
	if ! wf_may "$f"; then
		printf '  %s✖ %s%s\n' "$RE" "$WF_WHY" "$R"
		term_close "nothing changed" "$RE"
		return
	elif ! wf_get "$f" || ! bg_dir || ! mkdir -p "$BG_DIR/edit"; then
		term_close "nothing changed" "$RE"
		return
	fi
	old=$WF_OLD t=$BG_DIR/edit/${f##*/}
	if ! (umask 077 && printf '%s' "$old" >"$t"); then
		term_close "✖ no copy for the editor could be written" "$RE"
		return
	fi
	GATE_READ=1 edit_file "$t"
	new=$(cat -- "$t" && printf x)
	new=${new%x}
	if [[ $new == "$old" ]]; then
		rm -f -- "$t"
		term_close "${f##*/} unchanged"
		return
	fi
	env_names "$old" "$new"
	if ! confirm_yes "  Write $f? [y/N] "; then
		rm -f -- "$t"
		term_close "${f##*/} unchanged"
		return
	fi
	WF_DIR=$SVC_BACKUPS/$u
	if ! wf_get "$f" || [[ $WF_OLD != "$old" ]]; then
		rm -f -- "$t"
		term_close "✖ $f changed meanwhile: nothing was written" "$RE"
		return
	elif ! wf_put "$t" "$f"; then
		rm -f -- "$t"
		term_close "✖ $f was not written" "$RE"
		return
	fi
	rm -f -- "$t"
	[[ -z $WF_MADE ]] || printf '  The old file is %s\n' "$WF_MADE"
	if [[ -n $EV_PID ]]; then restart_after "$u"; else term_close "✔ saved: it counts from the next start" "$GR"; fi
}

# Hardening (X) ------------------------------------------------------------------------
# Only what takes away something no normal service uses. Left out on purpose: ProtectClock
# closes every device, PrivateTmp hides sockets others look for in /tmp, RemoveIPC breaks
# PostgreSQL, ProtectSystem and ProtectHome depend on where the service writes.
HARD_SET=(ProtectControlGroups ProtectKernelTunables ProtectKernelModules ProtectKernelLogs
	ProtectHostname LockPersonality RestrictRealtime RestrictSUIDSGID)
hard_odd() { # unit : 0 = it runs other people's programs, or is part of the system itself
	needs_guard restart "$1" && return 0
	case ${1%.service} in
	cron | crond | anacron | atd | ssh@* | sshd@* | *getty@* | user@* | user-* | systemd-* | dbus-* | polkit | sudo* | \
		docker | containerd | podman* | kubelet | k3s* | crio | libvirt* | virt* | lxc* | lxd* | incus* | pve* | snap* | \
		*dm | display-manager | packagekit | unattended-upgrades | apt-* | dnf* | supervisor* | pm2* | \
		rsyslog | syslog* | klogd | auditd | ufw | firewalld | *tables | fail2ban | wg-quick@* | openvpn* | strongswan* | ipsec | tailscaled | \
		chrony* | ntp* | rtkit* | pipewire* | pulse* | jack* | *runner* | jenkins* | cockpit* | webmin)
		return 0
		;;
	esac
	return 1
}
hard_rows() { # stdin: systemd-analyze security -> weight, setting and text, worst first, between tabs ; the last line: -1, S, score
	LC_ALL=C awk '
	/Overall exposure level/ { sub(/.*: /, ""); split($0, a, " "); s = a[1] " " a[2]; next }
	/[ \t][0-9]+\.[0-9]+[ \t]*$/ {
		w = $NF; sub(/^[ \t]*[^ \t]+[ \t]+/, ""); sub(/[ \t]+[0-9.]+[ \t]*$/, "")
		k = $1; sub(/^[^ \t]+[ \t]+/, ""); gsub(/\t/, " ")
		sub(/^CapabilityBoundingSet=~/, "", k); print w "\t" k "\t" $0
	}
	END { if (s != "") print "-1\tS\t" s }' | LC_ALL=C sort -t $'\t' -k1,1rn
}
hard_read() { # unit -> HR (finding lines), HS (score)
	local l
	HR=() HS=""
	while IFS= read -r l; do
		case $l in $'-1\tS\t'*) HS=${l##*$'\t'} ;; *) HR+=("$l") ;; esac
	done < <(env COLUMNS=250 systemd-analyze security --no-pager "$1" 2>/dev/null | hard_rows)
}
hard_pick() { # unit -> HP (settings to add), HX (only when it never uses sudo), HU (user), HN (left out: the unit says no)
	local l k v show cat nnp=no w
	HP=() HX=() HU="" HN=""
	show=$(sd show -p "User,DynamicUser,NoNewPrivileges,$(IFS=, && printf '%s' "${HARD_SET[*]}")" -- "$1" 2>/dev/null)
	cat=$(sd cat "$1" 2>/dev/null)
	while IFS='=' read -r k v; do
		case $k in
		User) HU=$v ;;
		NoNewPrivileges) nnp=$v ;;
		esac
	done <<<"$show"
	[[ $HU == root || $HU == 0 ]] && HU=""
	[[ $'\n'$show$'\n' == *$'\nDynamicUser=yes\n'* ]] && nnp=yes
	for w in "${HARD_SET[@]}"; do
		[[ $'\n'$show$'\n' == *$'\n'"$w=no"$'\n'* ]] || continue # on already, or unknown to this systemd
		l=$(grep -E "^[[:space:]]*$w[[:space:]]*=" <<<"$cat" | tail -n 1)
		if [[ -n $l ]]; then # somebody wrote "no" there for a reason
			HN+="${HN:+, }$w"
		# For a service with a user of its own all but this one also bring NoNewPrivileges.
		elif [[ -z $HU || $nnp == yes || $w == ProtectControlGroups ]]; then
			HP+=("$w")
		else HX+=("$w"); fi
	done
}
hard_alive() { up_after "$1" 5 && [[ $UP_SUB == running ]]; } # unit : 0 = it still runs 5 seconds after the restart
hard_back() { # unit old-text : the drop-in as it was before
	if [[ -n $2 ]]; then wf_set "$WF_MADE" "$DF"; else wf_rm "$DF"; fi
	sd_reload
	run_shown as_root systemctl reset-failed "$1" >/dev/null 2>&1
	run_shown as_root systemctl restart "$1"
}
do_harden() { # X
	local u old l w i a="" tt rc=0
	need_sd X hardening || return
	if [[ $SCOPE == user ]]; then
		toast "user services cannot use these settings — S switches to the system services" "$YE"
		return
	fi
	drop_file "$u" hardening
	term_open "Hardening — ${u%.service}"
	printf '  asking systemd-analyze security…\n'
	hard_read "$u"
	if [[ -n $HS ]]; then
		printf '\n  exposure: %s%s%s   (0 = locked in, 10 = may do everything its user may)\n\n' "$B" "$HS" "$R"
		for ((i = 0; i < ${#HR[@]} && i < 10; i++)); do
			IFS=$'\t' read -r w l tt <<<"${HR[i]}"
			ctl_clean tt "$tt"
			clip_to tt "$tt" $((COLS > 60 ? COLS - 53 : 8))
			printf '  %4s  %-41s  %s\n' "$w" "${l:0:41}" "$tt"
		done
		((${#HR[@]} <= 10)) || printf '  %sand %s smaller ones: systemd-analyze security %s%s\n' "$DI" "$((${#HR[@]} - 10))" "$u" "$R"
	else printf '  %sthis systemd cannot rate services (systemd-analyze security).%s\n' "$YE" "$R"; fi
	printf '\n'
	if ! writes_ok || ! drop_may || ! wf_get "$DF"; then
		term_close "${TOAST:-nothing changed}" "$YE"
		return
	fi
	old=$WF_OLD
	hard_pick "$u"
	if hard_odd "$u"; then
		printf '  %sThis service runs programs of others or belongs to the system: it needs rights that\n  a normal service does not. Nothing is offered here; e writes your own drop-in.%s\n' "$YE" "$R"
		a=none
	elif [[ ${V_SUB[$GI]} != running ]]; then
		printf '  %sIt does not run now, and only a restart can show that it still works with less.%s\n' "$YE" "$R"
		a=none
	elif ((${#HP[@]} + ${#HX[@]} == 0)); then
		printf '  Everything that is safe for a normal service is on already.\n'
		a=none
	fi
	[[ -z $HN ]] || printf '  Left alone, because the unit sets it itself: %s\n' "$HN"
	if [[ -n $old ]]; then
		if [[ $a == none ]]; then l="t takes the settings of this tool back"; else l="h adds what is missing, t takes the settings of this tool back"; fi
		ask a "  $l, Enter goes back: "
		case $a in
		[tT])
			hard_take "$u"
			return
			;;
		[hH]) ((${#HP[@]} + ${#HX[@]})) && ! hard_odd "$u" && [[ ${V_SUB[$GI]} == running ]] || a=none ;;
		*) a=none ;;
		esac
	fi
	if [[ $a == none ]]; then
		term_close "" ""
		return
	fi
	if ((${#HX[@]})); then
		printf '  It runs as %s. These also stop it from using sudo or any other setuid program:\n' "$HU"
		printf '    %s\n' "${HX[@]}"
		confirm_extra "  Does it never use one, so that they can go in too? [y/N] " && HP+=("${HX[@]}")
	fi
	if ((${#HP[@]} == 0)); then
		term_close "nothing changed"
		return
	fi
	if ! wf_new < <(
		if [[ -n $old ]]; then printf '%s' "$old"; else printf '# Hardening set with the toolbox (services tool, key X).\n[Service]\n'; fi
		printf '%s=yes\n' "${HP[@]}"
	); then
		term_close "nothing changed" "$RE"
		return
	fi
	drop_show "$old" "$TMPF"
	printf '  The service is restarted to test it. When it does not stay up for 5 seconds, this is\n  taken back and it is started as before. Look at what it does for you afterwards too.\n\n'
	if ! confirm_yes "  Write it and restart ${u%.service}? [y/N] "; then
		rm -f -- "$TMPF"
		term_close "nothing changed"
		return
	fi
	drop_put "$TMPF" "$old" || rc=1
	rm -f -- "$TMPF"
	if ((rc)); then
		term_close "✖ nothing was written" "$RE"
		return
	fi
	if sd_reload && run_verb restart "$u" "$GI" && { [[ -n $GATE ]] || hard_alive "$u"; }; then
		if [[ -z $GATE ]]; then
			l=$HS
			hard_read "$u"
			printf '  exposure: %s, before %s\n' "$HS" "$l"
			show_status "$u"
		fi
		term_close "✔ ${u%.service} runs with the new settings" "$GR"
		return
	fi
	printf '  %s✖ it did not stay up: the settings are taken back.%s\n\n' "$RE" "$R"
	hard_back "$u" "$old"
	if hard_alive "$u"; then
		term_close "nothing changed: ${u%.service} does not work with these settings" "$RE"
	else
		show_status "$u"
		term_close "✖ the settings are gone again, but ${u%.service} does not run: see its log (L)" "$RE"
	fi
}
hard_take() { # unit (open terminal) : our drop-in goes
	drop_show "$old" /dev/null
	if ! confirm_yes "  Remove $DF? [y/N] "; then
		term_close "nothing changed"
	elif drop_rm && sd_reload; then
		if [[ ${V_SUB[$GI]} == running ]]; then restart_after "$1"; else term_close "✔ the settings are gone" "$GR"; fi
	else term_close "✖ it could not be removed" "$RE"; fi
}

# Must run (W) ---------------------------------------------------------------------------
must_load() { # -> MUST, "scope|unit" lines between line feeds
	local l
	MUST=$'\n'
	[[ -r $MUST_FILE ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		case $l in system\|?* | user\|?*) MUST+="$l"$'\n' ;; esac
	done <"$MUST_FILE"
}
must_on() { [[ $MUST == *$'\n'"$SCOPE|$1"$'\n'* ]]; } # unit
must_down() {                                          # index : marked, and it does not run
	case ${V_ACT[$1]} in active | activating | reloading) return 1 ;; esac
	must_on "${V_UNIT[$1]}"
}
do_must() { # W
	local u k a t=$MUST_FILE.$$.tmp
	need_bk || return
	sel_svc || {
		not_here W "the mark is for services"
		return
	}
	u=${V_UNIT[$GI]}
	if [[ ${V_KIND[$GI]} == tpl ]]; then
		toast "$u is a template: mark one of its instances" "$YE"
		return
	fi
	must_load # another window may have changed it
	k="$SCOPE|$u"
	if must_on "$u"; then
		gate "unmark $u" || return
		MUST=${MUST/$'\n'"$k"$'\n'/$'\n'}
		a="${u%.service} is a service like any other again"
	else
		gate "mark $u as must run" || return
		MUST+="$k"$'\n'
		a="${u%.service} must run: --check is critical when it does not"
	fi
	if printf '# services tool: services that must run, scope|unit%s' "$MUST" >"$t" && mv -f -- "$t" "$MUST_FILE"; then
		toast "$a" "$GR"
	else
		rm -f -- "$t"
		must_load
		toast "✖ $MUST_FILE could not be written" "$RE"
		return
	fi
	start_scan "$a"
}

# Windows recovery actions (F) --------------------------------------------------------
rcv_read() { # stdin: sc qfailure -> RV_RESET, RV_CMD, RV_ACT ("restart 5000" …)
	local l v on=0
	RV_RESET=0 RV_CMD="" RV_ACT=()
	while IFS= read -r l; do
		l=${l%$'\r'}
		v=${l#*: }
		case $l in
		*RESET_PERIOD*:*) RV_RESET=${v//[!0-9]/} on=0 ;;
		*COMMAND_LINE*:*) RV_CMD=${v%"${v##*[![:space:]]}"} on=0 ;;
		*REBOOT_MESSAGE*:*) on=0 ;;
		*FAILURE_ACTIONS*:*) on=1 ;;
		esac
		((on)) && [[ $l == *"-- Delay = "* ]] || continue
		v=${l##*Delay = }
		v=${v%%[!0-9]*}
		case $l in
		*RESTART*) RV_ACT+=("restart ${v:-0}") ;;
		*REBOOT*) RV_ACT+=("reboot ${v:-0}") ;;
		*RUN*) RV_ACT+=("run ${v:-0}") ;;
		*) RV_ACT+=("nothing 0") ;;
		esac
	done
	[[ $RV_CMD == *:* && $RV_CMD == *COMMAND_LINE* ]] && RV_CMD=""
	RV_RESET=${RV_RESET:-0}
}
rcv_check() {
	if [[ $r_1 == nothing && $r_2$r_3 != nothingnothing ]] || [[ $r_2 == nothing && $r_3 != nothing ]]; then
		form_bad r_3 "after a failure where nothing happens it stays down: the later ones must be nothing too"
		return 1
	fi
	[[ $r_d =~ ^[0-9]{1,5}$ ]] || {
		form_bad r_d "a number of seconds"
		return 1
	}
	[[ $r_r =~ ^[0-9]{1,8}$ ]] || {
		form_bad r_r "a number of seconds (86400 = a day)"
		return 1
	}
}
rcv_arg() { # actions delay-ms -> RA, what sc failure wants after actions=
	local a
	RA=""
	[[ $1 == nothing* ]] && return 0
	for a in $1; do
		if [[ $a == nothing ]]; then RA+="//0"; else RA+="${RA:+/}$a/$2"; fi
	done
}
do_recovery() { # F on Windows
	local n i r_1 r_2 r_3 r_d r_r r_e flag=n bad=0 opts="nothing|restart|reboot"
	need_bk || return
	[[ $BK == windows ]] || {
		toast "recovery actions belong to Windows — here Restart= in the unit decides (e)" "$YE"
		return
	}
	sel_svc || {
		not_here F "recovery works on services"
		return
	}
	action_busy && return
	n=${V_UNIT[$GI]}
	term_open "When it fails — $n"
	rcv_read < <(wsc qfailure "$n" 8192)
	[[ $(wsc qfailureflag "$n" 2>/dev/null) == *TRUE* ]] && flag=y
	for ((i = 0; i < ${#RV_ACT[@]}; i++)); do
		printf '  failure %s: %s after %s s\n' "$((i + 1))" "${RV_ACT[i]% *}" "$((${RV_ACT[i]#* } / 1000))"
	done
	if ((${#RV_ACT[@]})); then
		printf '  later ones do the same as the last; counting starts again after %s s without a failure\n' "$RV_RESET"
	else printf '  Windows does nothing when it fails.\n'; fi
	[[ -z $RV_CMD ]] || printf '  the program to run: %s\n' "$RV_CMD"
	printf '\n'
	if ! ((ADMIN)); then
		printf '  %sTo change it, start Git Bash as administrator.%s\n' "$YE" "$R"
		term_close "" ""
		return
	fi
	r_1=${RV_ACT[0]:-nothing 0}
	r_2=${RV_ACT[1]:-$r_1}
	r_3=${RV_ACT[2]:-$r_2}
	r_d=$((${r_1#* } / 1000))
	[[ -z $RV_CMD ]] || opts+="|run"
	form_new
	form_add r_1 "1st failure" pick "${r_1% *}" "" "$opts"
	form_add r_2 "2nd failure" pick "${r_2% *}" "" "$opts"
	form_add r_3 "later ones" pick "${r_3% *}" "" "$opts"
	form_add r_d "after (seconds)" text "$r_d" "the wait before each action"
	form_add r_r "count again after" text "$([[ $RV_RESET == 0 ]] && echo 86400 || echo "$RV_RESET")" "seconds without a failure"
	form_add r_e "also on errors" yn "$flag" "when it stops with an error code, not only when it crashes"
	form_run Continue rcv_check || {
		term_close "nothing changed"
		return
	}
	[[ $r_1$r_2$r_3 != *reboot* ]] || printf '  %sreboot restarts the whole machine when this service fails.%s\n' "$YE" "$R"
	rcv_arg "$r_1 $r_2 $r_3" $((10#$r_d * 1000))
	[[ -n $RA ]] || r_r=0
	printf '  on failure: %s, %s, then %s\n' "$r_1" "$r_2" "$r_3"
	if ! confirm_yes "  Change it? [y/N] "; then
		term_close "nothing changed"
		return
	fi
	if [[ -z $GATE ]] && ! win_backup "$n"; then
		term_close "✖ the old record could not be saved: nothing changed" "$RE"
		return
	fi
	run_shown wsc failure "$n" reset= "$((10#$r_r))" actions= "$RA" || bad=1
	if [[ $r_e != "$flag" ]]; then
		run_shown wsc failureflag "$n" "$([[ $r_e == y ]] && echo 1 || echo 0)" || bad=1
	fi
	[[ -n $GATE ]] || run_read wsc qfailure "$n" 8192
	if ((bad)); then term_close "✖ Windows refused a change — see the output" "$RE"; else term_close "✔ $n: recovery changed" "$GR"; fi
}

# New services ----------------------------------------------------------------
ok_svc_name() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_.@-]*$ && ${#1} -le 64 ]]; }

split_cmd() { # "cmd args" -> SC0 (first word) and SCA (the rest)
	SC0=${1%%[[:space:]]*}
	SCA=${1#"$SC0"}
	SCA=${SCA#"${SCA%%[![:space:]]*}"}
}

unit_text() { # -> the systemd unit on stdout (globals from do_new)
	printf '[Unit]\nDescription=%s\n' "$N_DESC"
	if [[ $N_NET == 1 ]]; then
		printf 'Wants=network-online.target\nAfter=network-online.target\n'
	fi
	printf '\n[Service]\nType=%s\nExecStart=%s\n' "$N_TYPE" "$N_EXEC"
	[[ -n $N_USER ]] && printf 'User=%s\n' "$N_USER"
	[[ -n $N_WD ]] && printf 'WorkingDirectory=%s\n' "$N_WD"
	local e
	for e in $N_ENV; do printf 'Environment=%s\n' "$e"; done
	printf 'Restart=%s\n' "$N_RST"
	[[ $N_RST != no ]] && printf 'RestartSec=2\n'
	if [[ $SCOPE == system && -z $N_USER ]]; then
		printf '# Hardening that rarely breaks a service; relax it if yours needs more.\n'
		printf 'NoNewPrivileges=yes\nPrivateTmp=yes\n'
	fi
	printf '\n[Install]\nWantedBy=%s\n' "$([[ $SCOPE == user ]] && echo default.target || echo multi-user.target)"
}

openrc_text() {
	split_cmd "$N_EXEC"
	printf '#!/sbin/openrc-run\n# Written by the CLI Toolbox services tool.\n\n'
	printf 'description="%s"\n' "$N_DESC"
	printf 'command="%s"\n' "$SC0"
	[[ -n $SCA ]] && printf 'command_args="%s"\n' "$SCA"
	[[ -n $N_USER ]] && printf 'command_user="%s"\n' "$N_USER"
	[[ -n $N_WD ]] && printf 'directory="%s"\n' "$N_WD"
	printf 'supervisor=supervise-daemon\n'
	if [[ $N_RST != no ]]; then
		printf 'respawn_delay=2\nrespawn_max=0\n'
	fi
	local e
	for e in $N_ENV; do printf 'export %s\n' "$e"; done
	printf '\ndepend() {\n'
	[[ $N_NET == 1 ]] && printf '\tneed net\n'
	printf '\tafter firewall\n}\n'
}

sysv_text() { # -> an LSB-tagged /etc/init.d script on stdout
	local el
	el=$(shq "exec $N_EXEC")
	printf '#!/bin/sh\n'
	printf '### BEGIN INIT INFO\n'
	printf '# Provides:          %s\n' "$N_NAME"
	if [[ $N_NET == 1 ]]; then
		printf '# Required-Start:    $network $remote_fs\n'
		printf '# Required-Stop:     $network $remote_fs\n'
	fi
	printf '# Default-Start:     2 3 4 5\n'
	printf '# Default-Stop:      0 1 6\n'
	printf '# Short-Description: %s\n' "$N_DESC"
	printf '### END INIT INFO\n'
	printf '# CLI Toolbox services (sysv) — created by the services tool.\n'
	printf '# It starts the command in the background and stops the pid it wrote;\n'
	printf '# a program that daemonizes itself needs start-stop-daemon instead.\n'
	printf '# A pid can be handed to another program after ours has gone, so the\n'
	printf '# start time of the process is kept beside the pid and checked before\n'
	printf '# any signal: a stale pid file never gets a stranger killed.\n\n'
	printf 'NAME=%s\n' "$N_NAME"
	printf 'PIDFILE=/run/%s.pid\n' "$N_NAME"
	printf 'STARTFILE=/run/%s.start\n' "$N_NAME"
	[[ -n $N_WD ]] && printf 'WORKDIR=%s\n' "$(shq "$N_WD")"
	[[ -n $N_USER ]] && printf 'RUNAS=%s\n' "$(shq "$N_USER")"
	printf '\n'
	# Field 22 of /proc/<pid>/stat (20th after the name) is the start time.
	printf 'born() { [ -r "/proc/$1/stat" ] && sed '"'"'s/^.*) //'"'"' "/proc/$1/stat" 2>/dev/null | cut -d" " -f20; }\n'
	printf 'running() {\n'
	printf '\t[ -f "$PIDFILE" ] || return 1\n'
	printf '\tpid=$(cat "$PIDFILE" 2>/dev/null)\n'
	printf '\tcase $pid in "" | *[!0-9]*) return 1 ;; esac\n'
	printf '\tkill -0 "$pid" 2>/dev/null || return 1\n'
	printf '\t[ "$(born "$pid")" = "$(cat "$STARTFILE" 2>/dev/null)" ]\n'
	printf '}\n\n'
	printf 'start() {\n'
	printf '\tif running; then echo "%s is already running"; return 0; fi\n' "$N_NAME"
	printf '\t[ -n "${WORKDIR:-}" ] && cd "$WORKDIR" 2>/dev/null\n'
	printf '\tif [ -n "${RUNAS:-}" ]; then\n'
	printf '\t\tsu -s /bin/sh -c %s "$RUNAS" >/dev/null 2>&1 &\n' "$el"
	printf '\telse\n'
	printf '\t\tsh -c %s >/dev/null 2>&1 &\n' "$el"
	printf '\tfi\n'
	printf '\techo $! >"$PIDFILE"\n'
	printf '\tborn $! >"$STARTFILE"\n'
	printf '\techo "%s started"\n}\n\n' "$N_NAME"
	printf 'stop() {\n'
	printf '\tif ! running; then echo "%s is not running"; rm -f "$PIDFILE" "$STARTFILE"; return 0; fi\n' "$N_NAME"
	printf '\ti=0\n'
	printf '\tkill "$pid" 2>/dev/null\n'
	printf '\twhile running && [ "$i" -lt 10 ]; do i=$((i + 1)); sleep 1; done\n'
	printf '\tif running; then kill -9 "$pid" 2>/dev/null; fi\n'
	printf '\trm -f "$PIDFILE" "$STARTFILE"\n'
	printf '\techo "%s stopped"\n}\n\n' "$N_NAME"
	printf 'case "$1" in\n'
	printf '\tstart) start ;;\n'
	printf '\tstop) stop ;;\n'
	printf '\trestart) stop; start ;;\n'
	printf '\treload) if running; then kill -HUP "$(cat "$PIDFILE")"; else echo "%s is not running"; exit 1; fi ;;\n' "$N_NAME"
	printf '\tstatus) if running; then echo "%s is running (pid $(cat "$PIDFILE"))"; else echo "%s is stopped"; exit 3; fi ;;\n' "$N_NAME" "$N_NAME"
	printf '\t*) echo "usage: $0 {start|stop|restart|reload|status}"; exit 2 ;;\n'
	printf 'esac\n'
}

launchd_text() {
	local w
	printf '<?xml version="1.0" encoding="UTF-8"?>\n'
	printf '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
	printf '<plist version="1.0">\n<dict>\n'
	printf '\t<key>Label</key>\n\t<string>%s</string>\n' "$N_NAME"
	printf '\t<key>ProgramArguments</key>\n\t<array>\n'
	for w in $N_EXEC; do printf '\t\t<string>%s</string>\n' "$w"; done
	printf '\t</array>\n\t<key>RunAtLoad</key>\n\t<true/>\n'
	case $N_RST in
	always) printf '\t<key>KeepAlive</key>\n\t<true/>\n' ;;
	on-failure) printf '\t<key>KeepAlive</key>\n\t<dict>\n\t\t<key>SuccessfulExit</key>\n\t\t<false/>\n\t</dict>\n' ;;
	esac
	[[ -n $N_WD ]] && printf '\t<key>WorkingDirectory</key>\n\t<string>%s</string>\n' "$N_WD"
	[[ -n $N_USER && $SCOPE == system ]] && printf '\t<key>UserName</key>\n\t<string>%s</string>\n' "$N_USER"
	if [[ -n $N_ENV ]]; then
		printf '\t<key>EnvironmentVariables</key>\n\t<dict>\n'
		for w in $N_ENV; do printf '\t\t<key>%s</key>\n\t\t<string>%s</string>\n' "${w%%=*}" "${w#*=}"; done
		printf '\t</dict>\n'
	fi
	printf '\t<key>StandardOutPath</key>\n\t<string>%s</string>\n' "$N_LOG"
	printf '\t<key>StandardErrorPath</key>\n\t<string>%s</string>\n' "$N_LOG"
	printf '</dict>\n</plist>\n'
}

svc_new_check() { # form check -> N_NAME without its suffix, file, SC0
	local w
	N_NAME=${N_NAME%.service}
	N_NAME=${N_NAME%.plist}
	ok_svc_name "$N_NAME" || {
		form_bad N_NAME "letters, digits, - _ . @ only"
		return 1
	}
	case $BK in
	systemd) file="$dir/$N_NAME.service" ;;
	openrc | sysv) file="$dir/$N_NAME" ;;
	launchd) file="$dir/$N_NAME.plist" ;;
	esac
	[[ ! -e $file ]] || {
		form_bad N_NAME "$file already exists"
		return 1
	}
	for w in ${V_UNIT[@]+"${V_UNIT[@]}"}; do
		if [[ $w == "$N_NAME" || $w == "$N_NAME.service" ]]; then
			form_bad N_NAME "a service named $N_NAME already exists"
			return 1
		fi
	done
	split_cmd "$N_EXEC"
	if [[ $SC0 != /* ]]; then
		w=""
		[[ -n $SC0 ]] && w=$(command -v "$SC0" 2>/dev/null)
		[[ $w == /* ]] && w=" — $SC0 is $w here"
		[[ $w == " "* ]] || w=" (e.g. /usr/bin/node)"
		form_bad N_EXEC "start with an absolute path$w"
		return 1
	fi
	for w in $N_ENV; do
		[[ $w == [A-Za-z_]*=* ]] || {
			form_bad N_ENV "\"$w\" is not KEY=VALUE"
			return 1
		}
	done
	return 0
}

do_new() { # i : a new service from a template
	need_bk || return
	writes_ok || return
	action_busy && return
	((SHEET <= 1)) || {
		not_here i "new works on the SERVICES sheet"
		return
	}
	local dir file a tmp
	case $BK in
	systemd)
		if [[ $SCOPE == user ]]; then dir="$HOME/.config/systemd/user"; else dir=/etc/systemd/system; fi
		;;
	openrc) dir=/etc/init.d ;;
	sysv) dir=$SERVICES_INITD ;;
	launchd)
		if [[ $SCOPE == user ]]; then dir="$HOME/Library/LaunchAgents"; else dir=/Library/LaunchDaemons; fi
		;;
	windows)
		win_new
		return
		;;
	*)
		toast "new services are not supported on $BK" "$YE"
		return
		;;
	esac
	bk_label
	term_open "New service ($BKL, $SCOPE)"
	N_USER="" N_TYPE=simple
	form_new
	form_note "Written to $dir."
	[[ $BK == sysv ]] && form_note "SysV has no supervisor: the script starts the process in the background and stops it by pid."
	form_add N_NAME name text "" "letters, digits, - _ . @"
	form_add N_DESC description text "" "empty = the name"
	form_add N_EXEC command text "" "absolute path, then arguments"
	[[ $SCOPE == system ]] && form_add N_USER "run as user" text "" "empty = root"
	form_add N_WD "working dir" text "" "optional"
	form_add N_RST restart pick on-failure "" "on-failure|always|no"
	[[ $BK == systemd ]] && form_add N_TYPE type pick simple "" "simple|exec|forking|oneshot|notify"
	form_add N_ENV environment text "" "KEY=VALUE … (optional)"
	form_add N_NET "after network" yn y "start after the network is up"
	form_run Continue svc_new_check || {
		term_close "new service cancelled"
		return
	}
	N_DESC=${N_DESC:-$N_NAME}
	if [[ $N_NET == y ]]; then N_NET=1; else N_NET=0; fi
	[[ $N_TYPE == oneshot && $N_RST == always ]] && N_RST=on-failure
	if [[ ! -x $SC0 ]]; then
		printf '  %s%s is not an executable file (yet).%s\n' "$YE" "$SC0" "$R"
		confirm_yes "  Continue anyway? [y/N] " || {
			term_close "new service cancelled"
			return
		}
	fi
	N_LOG="$HOME/Library/Logs/$N_NAME.log"
	[[ $SCOPE == system ]] && N_LOG="/Library/Logs/$N_NAME.log"
	printf '\n  %s%s%s\n' "$B" "$file" "$R"
	case $BK in
	systemd) unit_text ;;
	openrc) openrc_text ;;
	sysv) sysv_text ;;
	launchd) launchd_text ;;
	esac | sed 's/^/    /'
	printf '\n'
	confirm_yes "  Write it? [y/N] " || {
		printf '  cancelled — nothing written.\n'
		term_close "new service cancelled"
		return
	}
	tmp="${TMPDIR:-/tmp}/svc-new.$$"
	case $BK in
	systemd) unit_text ;;
	openrc) openrc_text ;;
	sysv) sysv_text ;;
	launchd) launchd_text ;;
	esac >"$tmp"
	[[ -d $dir ]] || run_shown w_root "$dir" mkdir -p "$dir"
	if ! run_shown w_root "$file" cp -- "$tmp" "$file"; then
		rm -f -- "$tmp"
		term_close "✖ could not write $file" "$RE"
		return
	fi
	rm -f -- "$tmp"
	case $BK in
	systemd)
		local -a rl=(systemctl)
		[[ $SCOPE == user ]] && rl+=(--user)
		[[ $SCOPE == system ]] && rl=(as_root "${rl[@]}")
		run_shown "${rl[@]}" daemon-reload
		if [[ -z $GATE ]] && command -v systemd-analyze >/dev/null 2>&1; then
			run_read sda verify "$file" || printf '  %ssee the warnings above (the unit is written).%s\n' "$YE" "$R"
		fi
		ask a "  Enable at boot and start it now? [Y/n] "
		if [[ $a != [nN]* ]]; then
			run_shown "${rl[@]}" enable --now "$N_NAME.service"
			show_status "$N_NAME.service"
		fi
		;;
	openrc)
		run_shown w_root "$file" chmod 755 "$file"
		ask a "  Add to the $RUNLEVEL runlevel and start it now? [Y/n] "
		if [[ $a != [nN]* ]]; then
			run_shown as_root rc-update add "$N_NAME" "$RUNLEVEL"
			run_shown as_root rc-service "$N_NAME" start
		fi
		;;
	sysv)
		run_shown w_root "$file" chmod 755 "$file"
		[[ -n $GATE ]] || run_read sh -n "$file" || printf '  %sthe init script has syntax errors (it is written).%s\n' "$YE" "$R"
		ask a "  Start it at boot and start it now? [Y/n] "
		if [[ $a != [nN]* ]]; then
			sv_boot_argv "$N_NAME" on
			run_shown as_root "${SVB_ARGV[@]}"
			run_shown as_root service "$N_NAME" start
			show_status "$N_NAME"
		fi
		;;
	launchd)
		[[ -n $GATE ]] || run_read plutil -lint "$file"
		ask a "  Load and start it now? [Y/n] "
		if [[ $a != [nN]* ]]; then
			ld_domain
			if [[ $SCOPE == system ]]; then run_shown as_root launchctl bootstrap "$LDD" "$file"; else run_shown launchctl bootstrap "$LDD" "$file"; fi
		fi
		;;
	esac
	term_close "✔ $N_NAME created" "$GR"
}

win_backup() { # name -> prints the saved record's path (exit 1 on failure)
	local n=$1 ts f old
	ts=$(date +%Y%m%d-%H%M%S)
	mkdir -p -- "$SVC_BACKUPS" 2>/dev/null || return 1
	f="$SVC_BACKUPS/win-${n//[^A-Za-z0-9_.-]/_}-$ts.txt"
	{
		printf '# sc qc / qdescription / qfailure %s (saved %s)\n' "$n" "$ts"
		printf '# restore with: sc create … (see the fields below)\n\n'
		wsc qc "$n" 8192
		printf '\n'
		wsc qdescription "$n" 8192
		printf '\n'
		wsc qfailure "$n" 8192
	} >"$f" 2>&1 || return 1
	# Newest 10 only; the rest are old copies of services already gone.
	old=$(ls -1t "$SVC_BACKUPS"/win-*.txt 2>/dev/null | sed -n '11,$p')
	if [[ -n $old ]]; then
		while IFS= read -r n; do
			[[ -n $n ]] && rm -f -- "$n"
		done <<<"$old"
	fi
	printf '%s\n' "$f"
}

win_new_check() {
	ok_svc_name "$n" || {
		form_bad n "letters, digits, - _ . @ only"
		return 1
	}
	[[ -n $p ]] || {
		form_bad p "which binary?"
		return 1
	}
}

win_new() { # i on Windows : sc create (a real service binary only)
	local n d p a
	term_open "New Windows service"
	form_new
	form_note "sc create registers a service binary. A plain program (node, python) is not one: it fails to start with error 1053. Wrap those with a service host such as NSSM or WinSW."
	form_add n "service name" text
	form_add d "display name" text "" "empty = the service name"
	form_add p "binary path" text "" 'C:\path\service.exe and its arguments'
	form_add a "start type" pick manual "" "manual|automatic|delayed"
	form_run Continue win_new_check || {
		term_close "cancelled"
		return
	}
	case $a in automatic) a=auto ;; delayed) a=delayed-auto ;; *) a=demand ;; esac
	confirm_yes "  Create $n? [y/N] " || {
		term_close "cancelled"
		return
	}
	if run_shown wsc create "$n" binPath= "$p" start= "$a" DisplayName= "${d:-$n}"; then
		term_close "✔ $n created" "$GR"
	else
		term_close "✖ sc create failed" "$RE"
	fi
}

do_remove() { # d : remove a service you created (never a vendor one)
	need_bk || return
	writes_ok || return
	action_busy && return
	sel_svc || {
		not_here d "remove works on services"
		return
	}
	local i=$GI u=${V_UNIT[$GI]} p=${V_PATH[$GI]} d=""
	if [[ $BK == windows ]]; then
		term_open "Remove — $u"
		printf '  service : %s\n' "$u"
		[[ -n ${V_EXTRA[$i]} ]] && printf '  image   : %s\n' "${V_EXTRA[$i]}"
		printf '\n  %ssc delete unregisters the service; the binary stays on disk.%s\n' "$YE" "$R"
		printf '  %sA copy of the SCM record is saved under %s.%s\n' "$DI" "$SVC_BACKUPS" "$R"
		printf '  %sThis cannot be undone from here.%s\n\n' "$YE" "$R"
		ask a "  Type the service name to delete it: "
		if [[ $a != "$u" ]]; then
			term_close "remove cancelled"
			return
		fi
		local bf
		if [[ -n $GATE ]]; then
			: # nothing is deleted, so nothing is saved
		elif bf=$(win_backup "$u"); then
			printf '  %s%s%s\n\n' "$DI" "$bf" "$R"
		else
			printf '  %scould not save a backup — continuing.%s\n\n' "$YE" "$R"
		fi
		run_shown wsc stop "$u"
		[[ -n $GATE ]] || win_stop_wait "$u"
		if run_shown wsc delete "$u"; then term_close "✔ $u deleted" "$GR"; else term_close "✖ sc delete failed" "$RE"; fi
		return
	fi
	if ((V_VEND[i])) || [[ -z $p ]]; then
		case $BK in
		sysv) toast "${V_NAME[$i]} was not written by this tool — use A to disable it instead" "$YE" ;;
		*) toast "${V_NAME[$i]} comes from a package — M masks or A disables it instead" "$YE" ;;
		esac
		return
	fi
	[[ $BK == systemd && -d $p.d ]] && d="$p.d"
	term_open "Remove — ${V_NAME[$i]}"
	printf '  file   : %s\n' "$p"
	[[ -n $d ]] && printf '  drop-in: %s\n' "$d"
	[[ $BK == openrc && -f /etc/conf.d/$u ]] && printf '  %s/etc/conf.d/%s is kept.%s\n' "$DI" "$u" "$R"
	printf '\n  %sThe service is stopped, disabled and its file deleted.%s\n\n' "$YE" "$R"
	confirm_yes "  Remove ${V_NAME[$i]}? [y/N] " || {
		printf '  cancelled — nothing removed.\n'
		term_close "remove cancelled"
		return
	}
	printf '\n'
	case $BK in
	systemd)
		local -a sc=(systemctl)
		[[ $SCOPE == user ]] && sc+=(--user)
		[[ $SCOPE == system ]] && sc=(as_root "${sc[@]}")
		run_shown "${sc[@]}" disable --now "$u"
		run_shown w_root "$p" rm -f -- "$p" || {
			term_close "✖ could not remove $p" "$RE"
			return
		}
		[[ -n $d ]] && run_shown w_root "$d" rm -rf -- "$d"
		run_shown "${sc[@]}" daemon-reload
		run_shown "${sc[@]}" reset-failed "$u" 2>/dev/null
		;;
	openrc)
		run_shown as_root rc-service "$u" stop
		run_shown as_root rc-update -a del "$u"
		run_shown w_root "$p" rm -f -- "$p" || {
			term_close "✖ could not remove $p" "$RE"
			return
		}
		;;
	launchd)
		ld_domain
		if [[ $SCOPE == system ]]; then run_shown as_root launchctl bootout "$LDD/$u"; else run_shown launchctl bootout "$LDD/$u"; fi
		run_shown w_root "$p" rm -f -- "$p" || {
			term_close "✖ could not remove $p" "$RE"
			return
		}
		;;
	sysv)
		run_shown as_root service "$u" stop
		sv_boot_argv "$u" off
		run_shown as_root "${SVB_ARGV[@]}"
		run_shown w_root "$p" rm -f -- "$p" || {
			term_close "✖ could not remove $p" "$RE"
			return
		}
		local dd lf
		for dd in /etc/rc0.d /etc/rc1.d /etc/rc2.d /etc/rc3.d /etc/rc4.d /etc/rc5.d /etc/rc6.d \
			/etc/rc.d/rc0.d /etc/rc.d/rc1.d /etc/rc.d/rc2.d /etc/rc.d/rc3.d \
			/etc/rc.d/rc4.d /etc/rc.d/rc5.d /etc/rc.d/rc6.d; do
			[[ -d $dd ]] || continue
			for lf in "$dd"/[SK][0-9][0-9]"$u"; do
				[[ -e $lf || -L $lf ]] && run_shown as_root rm -f -- "$lf"
			done
		done
		;;
	esac
	term_close "✔ ${V_NAME[$i]} removed" "$GR"
}

activate() { # Enter / o / second click
	if [[ $BK == none ]]; then
		start_scan
		return
	fi
	if ! sel_gi; then
		start_scan "refreshed"
		return
	fi
	case $SHEET in
	0 | 1) do_menu ;;
	2) do_timer_now ;;
	3) do_chain ;;
	4)
		action_busy && return
		term_open "${K_UNIT[$GI]}"
		run_read sd status --no-pager -n 10 -l "${K_UNIT[$GI]}"
		term_close "" ""
		;;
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
	KEY:t) do_toggle ;;
	KEY:R) do_verb restart R ;;
	KEY:A) do_boot ;;
	KEY:M) do_mask ;;
	KEY:c) do_clear ;;
	KEY:L) do_logs ;;
	KEY:v) do_view ;;
	KEY:e) do_edit ;;
	KEY:E) do_edit_full ;;
	KEY:D) do_deps ;;
	KEY:O) sheet_jump "opens the logs tool from a service, apps for pm2 and supervisord" ;;
	KEY:T) do_verify ;;
	KEY:S) do_scope ;;
	KEY:m) do_limits ;;
	KEY:H) do_restarts ;;
	KEY:f) do_log_query ;;
	KEY:V) do_env ;;
	KEY:X) do_harden ;;
	KEY:W) do_must ;;
	KEY:F) do_recovery ;;
	KEY:i) do_new ;;
	KEY:d) do_remove ;;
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
cli_verb() { # verb name : one of tool.conf's verbs= (act_cli, lib/tui.sh)
	local v=$1 n=$2 i gi=-1
	scan_apply <<EOF
$(scan_job)
EOF
	LOADED=1
	for i in ${V_ORD[@]+"${V_ORD[@]}"}; do
		[[ $n == "${V_NAME[$i]}" || $n == "${V_UNIT[$i]}" ]] && gi=$i && break
	done
	SHEET=0
	build_list
	if [[ $BK == none ]]; then
		cli_bad "no service manager found"
	elif ((gi < 0)) || ! cli_sel "$gi"; then
		cli_bad "no service named \"$n\" (see --list)"
	elif [[ ${V_KIND[$gi]} == tpl ]]; then
		cli_bad "$n is a template: name one instance of it"
	elif [[ $v != *able ]]; then
		do_verb "$v"
	elif [[ $BK == windows ]]; then
		cli_bad "$v is not available on Windows (A in the tool sets the start type)"
	else do_boot "$v"; fi
}

check_rows() { # [scope] : the findings of this scan; with a scope only its marked services
	local i n in=${1:+ ($1 service)}
	for i in ${V_ORD[@]+"${V_ORD[@]}"}; do
		[[ -z $in ]] || must_on "${V_UNIT[$i]}" || continue
		n=${V_NAME[$i]}
		# A unit named by hand may be written with its suffix.
		((${#CK_ONLY[@]})) && ! ck_want "$n" && n=${V_UNIT[$i]}
		if [[ ${V_ACT[$i]} == failed ]]; then
			ck_add crit "$n" "failed${V_RES[$i]:+: ${V_RES[$i]}}$in"
		elif must_down "$i"; then
			ck_add crit "$n" "must run, but is $([[ ${V_ACT[$i]} == missing ]] && echo "not installed any more" || echo "${V_ACT[$i]}")$in"
		elif [[ ${V_RST[$i]} =~ ^[0-9]+$ ]] && ((V_RST[i] > 3)); then
			ck_add warn "$n" "restarted ${V_RST[$i]} times$in"
		elif ((${#CK_ONLY[@]})) && [[ ${V_ACT[$i]} != active && ${V_ACT[$i]} != running ]]; then
			ck_add crit "$n" "not running (${V_ACT[$i]})$in" # asked for by name
		else
			ck_add ok "$n" "${V_ACT[$i]}$in"
		fi
	done
}
check_lost() { # why : nobody can say how the marked services of this scope are
	local a b n
	while IFS='|' read -r a b; do
		[[ $a == "$SCOPE" ]] || continue
		n=${b%.service}
		((${#CK_ONLY[@]})) && ! ck_want "$n" && n=$b
		ck_add unknown "$n" "must run, not known if it does: $1"
	done <<<"$MUST"
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local w
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'services: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin services "$@" || return "$CK_RC"
	# cron has no session; the user manager can be there all the same (linger).
	[[ -n ${XDG_RUNTIME_DIR:-} || ! -d /run/user/${UID:-x}/systemd ]] || export XDG_RUNTIME_DIR=/run/user/$UID
	scan_apply <<EOF
$(scan_job)
EOF
	if [[ $BK == none ]]; then
		ck_add unknown - "no service manager found"
		ck_end
		return
	fi
	check_rows
	((${#V_UNIT[@]})) || check_lost "${BK_NOTE:-no services listed}"
	# The marks of the other scope, whichever one the tool starts in.
	w=user
	[[ $SCOPE == system ]] || w=system
	case $BK in systemd | launchd) ;; *) w="" ;; esac
	if [[ -n $w && $MUST == *$'\n'"$w|"* ]]; then
		SCOPE=$w
		if [[ $w == user && ! -O $MUST_FILE ]]; then
			check_lost "marked by another user, who has to run this check"
		else
			scan_apply <<EOF
$(scan_job)
EOF
			if ((${#V_UNIT[@]})); then check_rows "$w"; else check_lost "${BK_NOTE:-no services listed}"; fi
		fi
	fi
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i m
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'services: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	js_open services
	js_val manager "$BK" manager_version "$BK_VER" scope "$SCOPE" note "$BK_NOTE" boot_total "$BOOT_TOTAL"
	if [[ $BK == none ]]; then
		js_close
		return 1
	fi
	js_table services
	for i in ${V_ORD[@]+"${V_ORD[@]}"}; do
		m=""
		must_on "${V_UNIT[$i]}" && m=yes
		js_row name "${V_NAME[$i]}" unit "${V_UNIT[$i]}" description "${V_DESC[$i]}" state "${V_ACT[$i]}" \
			sub_state "${V_SUB[$i]}" boot "${V_BOOT[$i]}" pid# "${V_PID[$i]}" memory_kb# "${V_MEM[$i]}" \
			restarts# "${V_RST[$i]}" result "${V_RES[$i]}" file "${V_PATH[$i]}" \
			must_run "$m"
	done
	js_table timers
	for ((i = 0; i < ${#T_UNIT[@]}; i++)); do
		js_row name "${T_NAME[$i]}" unit "${T_UNIT[$i]}" state "${T_ACT[$i]}" next "${T_NEXT[$i]}" runs "${T_TRIG[$i]}"
	done
	js_table sockets
	for ((i = 0; i < ${#K_UNIT[@]}; i++)); do
		js_row unit "${K_UNIT[$i]}" kind "${K_KIND[$i]}" state "${K_ACT[$i]}" sub_state "${K_SUB[$i]}" boot "${K_BOOT[$i]}" \
			waits_for "${K_WHAT[$i]}" starts "${K_RUNS[$i]}" connections# "${K_CON[$i]}"
	done
	js_table boot
	for ((i = 0; i < ${#A_UNIT[@]}; i++)); do
		js_row unit "${A_UNIT[$i]}" time "${A_TIME[$i]}"
	done
	js_close
}

print_plain() {
	local i n f=0 run=0 mem
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "SERVICES MANAGER" "$TOOLBOX_VERSION"
	if [[ $BK == none ]]; then
		printf '  %s\n\n' "$BK_NOTE"
		return 1
	fi
	for ((i = 0; i < ${#V_UNIT[@]}; i++)); do
		[[ ${V_SUB[$i]} == running ]] && run=$((run + 1))
		[[ ${V_ACT[$i]} == failed ]] && f=$((f + 1))
	done
	printf '  %s · scope %s · %s services · %s running · %s failed\n' "${BK_VER:-$BK}" "$SCOPE" "${#V_UNIT[@]}" "$run" "$f"
	[[ -n $BK_NOTE ]] && printf '  %s\n' "$BK_NOTE"
	printf '\n  SERVICES\n'
	printf '  %-36s %-10s %-10s %-9s %-8s %s\n' NAME STATE SUB BOOT PID MEMORY
	for i in ${V_ORD[@]+"${V_ORD[@]}"}; do
		n=${V_NAME[$i]}
		((${#n} > 36)) && n="${n:0:35}~"
		mem=-
		[[ -n ${V_MEM[$i]} ]] && mem="$((V_MEM[i] / 1024))M"
		printf '  %-36s %-10s %-10s %-9s %-8s %s\n' "$n" "${V_ACT[$i]:--}" "${V_SUB[$i]:--}" "${V_BOOT[$i]:--}" "${V_PID[$i]:--}" "$mem"
	done
	if ((${#FAIL_ORD[@]})); then
		printf '\n  FAILED (%s)\n' "${#FAIL_ORD[@]}"
		for i in "${FAIL_ORD[@]}"; do
			n=${V_RES[$i]:-${V_SUB[$i]}}
			must_down "$i" && n="must run, but is ${V_ACT[$i]}"
			printf '  %-36s %s\n' "${V_NAME[$i]}" "$n"
		done
	fi
	if ((${#T_UNIT[@]})); then
		printf '\n  TIMERS (%s)\n' "${#T_UNIT[@]}"
		printf '  %-30s %-9s %-26s %s\n' TIMER STATE NEXT RUNS
		for ((i = 0; i < ${#T_UNIT[@]}; i++)); do
			printf '  %-30s %-9s %-26s %s\n' "${T_NAME[$i]}" "${T_ACT[$i]:--}" "${T_NEXT[$i]:--}" "${T_TRIG[$i]:--}"
		done
	fi
	if ((${#K_UNIT[@]})); then
		printf '\n  SOCKETS AND PATHS (%s)\n' "${#K_UNIT[@]}"
		printf '  %-36s %-9s %-28s %s\n' UNIT STATE STARTS "WAITS FOR"
		for ((i = 0; i < ${#K_UNIT[@]}; i++)); do
			printf '  %-36s %-9s %-28s %s\n' "${K_UNIT[$i]}" "${K_SUB[$i]:--}" "${K_RUNS[$i]:--}" "${K_WHAT[$i]:--}"
		done
	fi
	if ((${#A_UNIT[@]})); then
		printf '\n  BOOT%s (slowest first)\n' "${BOOT_TOTAL:+ $BOOT_TOTAL}"
		for ((i = 0; i < ${#A_UNIT[@]} && i < 10; i++)); do
			printf '  %-12s %s\n' "${A_TIME[$i]}" "${A_UNIT[$i]}"
		done
	fi
	printf '\n  %s\n\n' "Run ./cli.sh services in a terminal for the interactive UI."
	return 0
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
	if declare -F cli_help >/dev/null; then cli_help; fi
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'services: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'services: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'services: ./cli.sh services --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="SERVICES MANAGER"
	TUI_DWG="SVC-006"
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
			act_cli services "$@"
			exit $?
		fi
		printf 'services: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
