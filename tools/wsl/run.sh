#!/usr/bin/env bash
# ============================================================================
#  WSL MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Distros, their disks and their config on Windows (WSL 1 and 2).
#  Sheets 01 distros   02 disks   03 config (.wslconfig, wsl.conf)   04 kali
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  main action: open a shell · open the folder · edit
#         t start/terminate  D set default  K shut WSL down
#         E export to .tar  A export on a schedule  I import a .tar  d unregister (name typed)
#         c compact a disk (elevated shell)  e edit  v view  u upgrade v1 · m move
#         r refresh  / find  ? help  s settings
#         I install Kali · U default user · Enter creates its user · w open the Win-KeX GUI (installs it first) · W uninstall · S sessions · p/P add/remove WT profile (sheet 04)
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll · click a tab = switch
#  Flags  -l / --list plain tables; --list --json: JSON; -h / --help: this text
#         --check [NAME] limits, drives, exports: exit 0-3; --export-now NAME (the schedule)
#  Env    WSL_CONFIG: another .wslconfig; WSL_STATE: another state/; WSL_FIXTURES=DIR
#         replays recorded wsl.exe / reg.exe output (tests only)
#  Needs  Windows with wsl.exe; elsewhere it says so and exits 0.
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "WSL Manager needs bash."
	exit 1
}

SELF="${BASH_SOURCE[0]}"
# This script's folder without forking (see the nginx tool for why).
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

# Shared TUI runtime and the Windows helpers (lib/net.sh: nt_nopc, elevation),
# resolved from this script. A lone copy of this folder still prints its
# tables with --list; only the TUI needs the library.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
NT_LIB="${SCRIPT_DIR}/../../lib/net.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
# shellcheck source=../../lib/net.sh
[[ -r $NT_LIB ]] && . "$NT_LIB"
# shellcheck source=../../lib/sched.sh
[[ -r ${SCRIPT_DIR}/../../lib/sched.sh ]] && . "${SCRIPT_DIR}/../../lib/sched.sh"
# shellcheck source=../../lib/check.sh
[[ -r ${SCRIPT_DIR}/../../lib/check.sh ]] && . "${SCRIPT_DIR}/../../lib/check.sh"
# wsl.exe writes UTF-16 unless told otherwise; every call here (and the
# messages an action shows) wants UTF-8. It only affects wsl.exe itself.
export WSL_UTF8=1
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_nopc() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || kb_human() { KBH="$1 KB"; }

# --- State ------------------------------------------------------------------
SHEETS=4 # 0 distros  1 disks  2 config  3 kali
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
TUI_NAME="WSL Manager"
SUBTITLE="distros, disks, config, kali"
SHEET_FULL=(DISTROS DISKS CONFIG KALI)
SHEET_ABBR=(DIST DISK CONF KALI)
SHEET_COUNTED=(1 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="shell"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

WSL=pending # pending | ok | missing | other (not Windows)
WSL_ERR=""
LOADED=0
JOB="" # scan | act
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0)
FX=${WSL_FIXTURES:-}

WVER=""                         # WSL package version (wsl --version line 1)
KVER=""                         # kernel version (line 2)
WCONF=""                        # the .wslconfig path (unix form)
WSL_DEFVER=""                   # default WSL version for new distros, 1|2|"" (wsl --status, K4)
PF_FREE="" PF_TOT=""            # install-drive free/total KiB (df of the config folder, K4)
PF_TEXT=() PF_FAIL=0 PF_ARCH="" # kali_preflight() output (K4)

# One entry per registered distro (scan_apply)
D_NAME=() D_STATE=() D_VER=() D_DEF=() D_RUN=() D_BASE=() D_VHD=()
D_KB=() D_FREE=() D_TOT=() D_UID=() D_FLAGS=() D_OWNER=()
# Kali verdict per distro: yes|no|unknown (unknown = kali* name, not probed
# because stopped) plus the running-only probe fields (K2, scan_job Y rows).
D_KALI=() D_KOSVER=() D_KUSER=() D_KEX=() D_KEXV=() D_KSWIN=() D_KSSL=() D_KSESM=()
# Config rows: K_DI = distro index (-1 = .wslconfig); K_ST present|absent|unread
K_NAME=() K_PATH=() K_DI=() K_ST=() K_BODY=()

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# shellcheck source=watch.sh
. "$SCRIPT_DIR/watch.sh"

# --- Library-free core (works for --list from a lone folder) ----------------
wsl_win() { # 0 on Windows (Git Bash / Cygwin), or when fixtures replay one
	[[ -n $FX ]] && return 0
	case ${OSTYPE:-} in msys* | cygwin* | win32*) return 0 ;; esac
	return 1
}

UPC=ABCDEFGHIJKLMNOPQRSTUVWXYZ
lc_drive() { # letter -> LC, lower case (no case-conversion expansion in bash 3.2)
	local l=abcdefghijklmnopqrstuvwxyz t
	t=${UPC%%"$1"*}
	if ((${#t} < 26)); then LC=${l:${#t}:1}; else LC=$1; fi
}

w2u() { # windows path -> WU, the Git Bash / Cygwin form (no fork, no cygpath)
	local p=$1 mnt=/
	p=${p#'\\?\'}
	[[ -d /cygdrive ]] && mnt=/cygdrive/
	case $p in
	[A-Za-z]:*)
		lc_drive "${p:0:1}"
		p=${p:2}
		WU="${mnt}${LC}${p//\\//}"
		;;
	'\\'*) WU=${p//\\//} ;;
	*) WU=$p ;;
	esac
	WU=${WU%/}
}

# The lines of `wsl -l -v` (UTF-16 or UTF-8; bash's read drops the NULs) ->
# "name|state|version|default" records in LV_*. The header is the first
# non-empty line, whatever its language.
parse_list() { # file
	local l hdr=0 def name rest ver st
	LV_NAME=() LV_ST=() LV_VER=() LV_DEF=()
	[[ -r $1 ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		l=${l#$'\xef\xbb\xbf'}
		l=${l#$'\xff\xfe'}
		[[ $l == *[![:space:]]* ]] || continue
		((hdr)) || {
			hdr=1
			continue
		}
		l=${l#"${l%%[![:space:]]*}"}
		def=0
		if [[ $l == '*'* ]]; then
			def=1
			l=${l#\*}
			l=${l#"${l%%[![:space:]]*}"}
		fi
		name=${l%%[[:space:]]*}
		rest=${l#"$name"}
		rest=${rest#"${rest%%[![:space:]]*}"}
		rest=${rest%"${rest##*[![:space:]]}"}
		ver=${rest##*[[:space:]]}
		st=${rest%"$ver"}
		st=${st%"${st##*[![:space:]]}"}
		[[ $ver == [12] && -n $name && -n $st ]] || continue
		LV_NAME+=("$name")
		LV_ST+=("$st")
		LV_VER+=("$ver")
		LV_DEF+=("$def")
	done <"$1"
}

# `reg query …\Lxss /s` -> RG_* per distro key, RG_DEFAULT (a GUID).
parse_reg() { # file
	local l key="" k t v n=-1
	RG_GUID=() RG_NAME=() RG_BASE=() RG_VHD=() RG_VER=() RG_UID=() RG_FLAGS=() RG_OWNER=()
	RG_DEFAULT=""
	[[ -r $1 ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		case $l in
		HKEY_*)
			key=${l##*\\}
			if [[ $key == \{*\} ]]; then
				n=$((n + 1))
				RG_GUID[n]=$key
				RG_NAME[n]="" RG_BASE[n]="" RG_VHD[n]="" RG_VER[n]="" RG_UID[n]="" RG_FLAGS[n]="" RG_OWNER[n]=""
			else
				key=""
			fi
			;;
		"    "*REG_*)
			l=${l#"${l%%[![:space:]]*}"}
			k=${l%%    REG_*}
			t=${l#*    REG_}
			v=""
			[[ $t == *"    "* ]] && v=${t#*    }
			t=${t%%    *}
			if [[ -z $key ]]; then
				[[ $k == DefaultDistribution ]] && RG_DEFAULT=$v
				continue
			fi
			[[ $t == DWORD && $v == 0x* ]] && v=$((v))
			case $k in
			DistributionName) RG_NAME[n]=$v ;;
			BasePath) RG_BASE[n]=$v ;;
			VhdFileName) RG_VHD[n]=$v ;;
			Version) RG_VER[n]=$v ;;
			DefaultUid) RG_UID[n]=$v ;;
			Flags) RG_FLAGS[n]=$v ;;
			DockerDesktopBuildNumber) RG_OWNER[n]="Docker Desktop" ;;
			esac
			;;
		esac
	done <"$1"
}

owner_of() { # name [owner from the registry] -> OW, the app that manages it
	OW=${2:-}
	[[ -n $OW ]] && return 0
	case $1 in
	docker-desktop*) OW="Docker Desktop" ;;
	rancher-desktop*) OW="Rancher Desktop" ;;
	podman-machine*) OW="Podman" ;;
	esac
}

kali_name() { # name -> 0 when it looks like a Kali distro (kali*; K2 heuristic)
	local r=1
	shopt -s nocasematch
	[[ $1 == kali* ]] && r=0
	shopt -u nocasematch
	return $r
}

kali_cache_dir() { # -> KCD, where verified .wsl images are kept (K6)
	if [[ -n ${USERPROFILE:-} ]]; then
		w2u "$USERPROFILE"
		KCD="$WU/WSL/.downloads/kali"
	else
		KCD="$HOME/WSL/.downloads/kali"
	fi
}

kali_sha256() { # file -> KH (64 hex) ; 1 when no digest tool answers
	KH=""
	if command -v sha256sum >/dev/null 2>&1; then
		KH=$(sha256sum -- "$1" 2>/dev/null)
	elif command -v shasum >/dev/null 2>&1; then
		KH=$(shasum -a 256 -- "$1" 2>/dev/null)
	else
		return 1
	fi
	KH=${KH%%[[:space:]]*}
	[[ $KH =~ ^[0-9a-f]{64}$ ]]
}

# One in-distro probe batch (K1/K2), run as root so it also works before
# first-run user creation. Sections @@OS@@/@@CONF@@/@@KEX@@/@@SESS@@ are
# parsed by parse_kali_probe; stdout only, no secrets, no writes inside.
KALI_PROBE='printf "@@OS@@\n"; cat /etc/os-release 2>/dev/null; printf "@@CONF@@\n"; cat /etc/wsl.conf 2>/dev/null; printf "@@PASSWD@@\n"; cut -d: -f1,3 /etc/passwd; printf "@@KEX@@\n"; if command -v kex >/dev/null 2>&1; then echo HAVE; dpkg-query -W kali-win-kex 2>/dev/null | cut -f2; else echo NOPE; fi; printf "@@SESS@@\n"; if pgrep -x "Xtigervnc|Xvnc" >/dev/null 2>&1; then echo VNC1; else echo VNC0; fi; if pgrep -x xrdp >/dev/null 2>&1; then echo RDP1; else echo RDP0; fi; if pgrep -x xfce4-session >/dev/null 2>&1; then echo XFCE1; else echo XFCE0; fi'

wsl_run() { # name cmd... : capture into $TD/name, or replay $FX/name
	local n=$1 l
	shift
	if [[ -n $FX ]]; then
		if [[ -r $FX/$n ]]; then
			while IFS= read -r l || [[ -n $l ]]; do printf '%s\n' "$l"; done <"$FX/$n" >"$TD/$n"
		else
			: >"$TD/$n"
		fi
		return 0
	fi
	nt_nopc "$@" >"$TD/$n" 2>/dev/null
}

conf_body() { # file -> CB, its lines joined with \n (comments kept)
	local l
	CB=""
	[[ -r $1 ]] || return 1
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		CB+="$l"$'\n'
	done <"$1"
	CB=${CB%$'\n'}
	return 0
}

# Win-KeX's seamless X server is a Windows process, so it is looked up here.
VCX=0
kali_vcx() { # -> VCX, 1 while vcxsrv.exe runs on Windows
	VCX=0
	[[ -z $FX ]] || return 0
	case $(nt_nopc tasklist.exe /FI "IMAGENAME eq vcxsrv.exe" /NH 2>/dev/null) in
	*vcxsrv*) VCX=1 ;;
	esac
}

# The default user is wsl.conf's [user] default; without one it is the uid WSL
# keeps in the registry (Kali's first run and --set-default-user write there).
parse_kali_probe() { # file [registry uid] -> PV_OSID PV_OSVER PV_KUSER PV_KEX PV_KEXV PV_KSWIN PV_KSSL PV_KSESM
	local l sec="" inuser=0 v xfce=0 uid=${2:-} uname=""
	PV_OSID="" PV_OSVER="" PV_KUSER="" PV_KEX="no" PV_KEXV=""
	PV_KSWIN=0 PV_KSSL=0 PV_KSESM=0
	[[ -r $1 ]] || return 0
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		l=${l#$'\xef\xbb\xbf'}
		l=${l#$'\xff\xfe'}
		case $l in
		@@OS@@) sec=os ;;
		@@CONF@@) sec=conf inuser=0 ;;
		@@PASSWD@@) sec=passwd ;;
		@@KEX@@) sec=kex ;;
		@@SESS@@) sec=sess ;;
		'['*) [[ $l == '[user]' ]] && inuser=1 || inuser=0 ;;
		ID=*) [[ $sec == os ]] && PV_OSID=${l#ID=} ;;
		VERSION_ID=*) [[ $sec == os ]] && PV_OSVER=${l#VERSION_ID=} ;;
		default=*)
			if [[ $sec == conf ]] && ((inuser)); then PV_KUSER=${l#default=}; fi
			;;
		HAVE) [[ $sec == kex ]] && PV_KEX=yes ;;
		NOPE) [[ $sec == kex ]] && PV_KEX=no ;;
		VNC1) [[ $sec == sess ]] && PV_KSWIN=1 ;;
		RDP1) [[ $sec == sess ]] && PV_KSESM=1 ;;
		XFCE1) [[ $sec == sess ]] && xfce=1 ;;
		*)
			if [[ $sec == passwd ]]; then
				[[ -n $uid && -z $uname && ${l##*:} == "$uid" ]] && uname=${l%%:*}
			elif [[ $sec == kex && $PV_KEX == yes && $l == [0-9]* && $l != *[!0-9A-Za-z.:-]* ]]; then
				PV_KEXV=$l
			fi
			;;
		esac
	done <"$1"
	PV_OSID=${PV_OSID//\"/}
	PV_OSVER=${PV_OSVER//\"/}
	PV_KUSER=${PV_KUSER//\"/}
	PV_KUSER=${PV_KUSER#"${PV_KUSER%%[![:space:]]*}"}
	PV_KUSER=${PV_KUSER%"${PV_KUSER##*[![:space:]]}"}
	[[ -n $PV_KUSER ]] || PV_KUSER=$uname
	[[ $PV_KUSER == *[!A-Za-z0-9._-]* || -z $PV_KUSER ]] && PV_KUSER=root
	[[ $PV_OSVER == *[!0-9A-Za-z.:-]* ]] && PV_OSVER=""
	# Seamless: an Xfce session here and its X server on Windows (kali_vcx).
	((xfce && VCX)) && PV_KSSL=1
	return 0
}

# Emits: E|kind|text  W|wsl|kernel|wslconfig  D|name|state|ver|def|run|base|vhd|uid|flags|owner
#        Z|vhd|kb  F|dir|freekb|totalkb  K|name|path|di|state  B|row|line
#        Y|name|verdict|osver|user|kex|kexver|swin|ssl|sesm  (Kali probe)
scan_job() {
	if ! wsl_win; then
		printf 'E|other|WSL is a Windows feature: nothing to manage on this host.\n'
		return 0
	fi
	if [[ -z $FX ]] && ! command -v wsl.exe >/dev/null 2>&1; then
		printf 'E|missing|wsl.exe was not found: WSL is not installed (wsl --install, as administrator).\n'
		return 0
	fi
	local TD i j n nm st ver def run base vhd l f kb free tot cfg WV="" KV="" defv="" hist="" ext
	local -a vh=() dirs=()
	TD=$(mktemp -d "${TMPDIR:-/tmp}/wsl-scan.XXXXXX") || return 1
	# One batch: five forks in parallel, one wait.
	wsl_run list wsl.exe -l -v &
	wsl_run running wsl.exe -l --running -q &
	wsl_run version wsl.exe --version &
	wsl_run status wsl.exe --status &
	wsl_run reg reg.exe query 'HKCU\Software\Microsoft\Windows\CurrentVersion\Lxss' /s &
	wait

	parse_list "$TD/list"
	parse_reg "$TD/reg"
	# Running names (one per line, no header; "no running distributions"
	# matches no name).
	local runs=" "
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		l=${l#$'\xff\xfe'}
		l=${l#"${l%%[![:space:]]*}"}
		l=${l%"${l##*[![:space:]]}"}
		[[ -n $l && $l != *[[:space:]]* ]] && runs+="$l "
	done <"$TD/running"
	{
		IFS= read -r l && WV=${l##*: }
		IFS= read -r l && KV=${l##*: }
	} <"$TD/version"
	WV=${WV%$'\r'} KV=${KV%$'\r'}
	[[ $WV == *[!0-9.]* ]] && WV=""
	[[ $KV == *[!0-9A-Za-z.-]* ]] && KV=""
	# Default WSL version for new distros (K4 doctor); older wsl.exe has no
	# --status or localises the label, which degrades to "unread" there.
	while IFS= read -r l || [[ -n $l ]]; do
		l=${l%$'\r'}
		l=${l#$'\xff\xfe'}
		[[ $l == *Default\ Version* ]] && defv=${l##*: }
	done <"$TD/status"
	[[ $defv == [12] ]] || defv=""

	cfg=${WSL_CONFIG:-}
	if [[ -z $cfg ]]; then
		if [[ -n ${USERPROFILE:-} ]]; then
			w2u "$USERPROFILE"
			cfg="$WU/.wslconfig"
		else
			cfg="$HOME/.wslconfig"
		fi
	fi
	# The config folder's drive is the default install drive (K4 doctor).
	dirs+=("${cfg%/*}")
	printf 'W|%s|%s|%s|%s\n' "$WV" "$KV" "$cfg" "$defv"

	ws_host
	printf 'H|%s|%s\n' "$HOST_KB" "$HOST_CPU"

	# Registry entries give paths; `wsl -l -v` gives the state (and adds any
	# distro the registry read missed).
	local seen=" "
	for ((i = 0; i < ${#RG_NAME[@]}; i++)); do
		nm=${RG_NAME[$i]}
		[[ -n $nm ]] || continue
		seen+="$nm "
		st="" ver=${RG_VER[$i]:-?} def=0 run=0
		[[ ${RG_GUID[$i]} == "$RG_DEFAULT" ]] && def=1
		for ((j = 0; j < ${#LV_NAME[@]}; j++)); do
			[[ ${LV_NAME[$j]} == "$nm" ]] || continue
			st=${LV_ST[$j]} ver=${LV_VER[$j]}
			((LV_DEF[j])) && def=1
		done
		[[ $runs == *" $nm "* ]] && run=1
		[[ -n $st ]] || { if ((run)); then st=Running; else st=Stopped; fi; }
		base="" vhd=""
		if [[ -n ${RG_BASE[$i]} ]]; then
			w2u "${RG_BASE[$i]}"
			base=$WU
			[[ $ver == 2 ]] && vhd="$base/${RG_VHD[$i]:-ext4.vhdx}"
		fi
		owner_of "$nm" "${RG_OWNER[$i]}"
		printf 'D|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$nm" "$st" "$ver" "$def" "$run" \
			"$base" "$vhd" "${RG_UID[$i]}" "${RG_FLAGS[$i]}" "$OW"
		[[ -n $vhd ]] && vh+=("$vhd") dirs+=("$base")
		# Docker Desktop keeps images and volumes in a disk of its own beside it.
		if [[ $OW == "Docker Desktop" && $base == */main ]]; then
			ext=${base%/main}/disk/docker_data.vhdx
			vh+=("$ext")
			printf 'X|%s|%s\n' "$nm" "$ext"
		fi
	done
	for ((j = 0; j < ${#LV_NAME[@]}; j++)); do
		nm=${LV_NAME[$j]}
		[[ $seen == *" $nm "* ]] && continue
		run=0
		[[ $runs == *" $nm "* ]] && run=1
		owner_of "$nm"
		printf 'D|%s|%s|%s|%s|%s||||||%s\n' "$nm" "${LV_ST[$j]}" "${LV_VER[$j]}" "${LV_DEF[$j]}" "$run" "$OW"
	done

	# Disk sizes and the free space on their drives (plus the config folder's,
	# the K4 install-drive reading): two forks in parallel.
	if ((${#vh[@]} || ${#dirs[@]})); then
		if [[ -n $FX ]]; then
			wsl_run ls :
			wsl_run df :
		else
			if ((${#vh[@]})); then
				ls -ln -- "${vh[@]}" >"$TD/ls" 2>/dev/null &
			else
				: >"$TD/ls"
			fi
			df -kP -- "${dirs[@]}" >"$TD/df" 2>/dev/null &
			wait
		fi
		while IFS= read -r l || [[ -n $l ]]; do
			for f in "${vh[@]}"; do
				[[ $l == *" $f" ]] || continue
				read -r _ _ _ _ kb _ <<<"$l"
				[[ $kb == *[!0-9]* || -z $kb ]] || printf 'Z|%s|%s\n' "$f" "$((kb / 1024))" && hist+="$((kb / 1024))|$f"$'\n'
			done
		done <"$TD/ls"
		n=-1
		while IFS= read -r l || [[ -n $l ]]; do
			n=$((n + 1))
			((n == 0)) && continue
			read -r _ tot _ free _ <<<"$l"
			[[ -n ${dirs[n - 1]:-} && $free != *[!0-9]* ]] && printf 'F|%s|%s|%s\n' "${dirs[n - 1]}" "$free" "$tot"
		done <"$TD/df"
	fi

	# The history knows distros, not files: a distro's disks count as one.
	if [[ -n $hist && -n ${_UT_LIB_LOADED:-} ]]; then
		for ((i = 0; i < ${#RG_NAME[@]}; i++)); do
			[[ -n ${RG_NAME[$i]} && -n ${RG_BASE[$i]} ]] || continue
			w2u "${RG_BASE[$i]}"
			kb=0
			while IFS='|' read -r tot f; do
				[[ $f == "$WU/"* || $f == "${WU%/main}/disk/docker_data.vhdx" ]] && kb=$((kb + tot))
			done <<<"${hist%$'\n'}"
			((kb)) && printf '%s|%s\n' "$kb" "${RG_NAME[$i]}"
		done >"$TD/hist"
		ws_hist <"$TD/hist"
	fi
	if [[ -n ${_UT_LIB_LOADED:-} ]]; then
		for ((i = 0; i < ${#RG_NAME[@]}; i++)); do ok_distro_name "${RG_NAME[$i]}" && ws_xjob "${RG_NAME[$i]}"; done
	fi

	# Config: .wslconfig, then each distro's /etc/wsl.conf (read only while
	# the distro runs: reading a stopped one's files would start it).
	n=0
	if conf_body "$cfg"; then
		printf 'K|.wslconfig|%s|-1|present\n' "$cfg"
		while IFS= read -r l; do printf 'B|0|%s\n' "$l"; done <<<"$CB"
	else
		printf 'K|.wslconfig|%s|-1|absent\n' "$cfg"
	fi
	j=0
	for ((i = 0; i < ${#RG_NAME[@]}; i++)); do
		nm=${RG_NAME[$i]}
		[[ -n $nm ]] || continue
		n=$((n + 1))
		if [[ $runs == *" $nm "* ]]; then
			if [[ -n $FX ]]; then
				wsl_run "conf.$nm" :
				wsl_run "use.$nm" :
			else
				nt_nopc wsl.exe -d "$nm" -e cat /etc/wsl.conf >"$TD/conf.$nm" 2>/dev/null &
				nt_nopc wsl.exe -d "$nm" -e sh -c "$WS_PROBE" >"$TD/use.$nm" 2>/dev/null &
			fi
		fi
	done
	wait
	n=0
	for ((i = 0; i < ${#RG_NAME[@]}; i++)); do
		nm=${RG_NAME[$i]}
		[[ -n $nm ]] || continue
		n=$((n + 1))
		if [[ -s $TD/use.$nm ]]; then
			ws_parse "$TD/use.$nm"
			# WSL 1 has no VM: its numbers are this PC's.
			[[ ${RG_VER[$i]} == 1 ]] && PW_KB="" PW_AV="" PW_CPU=""
			printf 'M|%s|%s|%s|%s|%s|%s\n' "$nm" "$PW_KB" "$PW_AV" "$PW_CPU" "$PW_MEM" "$PW_IN"
		fi
		if [[ $runs != *" $nm "* ]]; then
			printf 'K|wsl.conf|/etc/wsl.conf|%s|unread\n' "$nm"
		elif [[ -s $TD/conf.$nm ]] && conf_body "$TD/conf.$nm"; then
			printf 'K|wsl.conf|/etc/wsl.conf|%s|present\n' "$nm"
			while IFS= read -r l; do printf 'B|%s|%s\n' "$n" "$l"; done <<<"$CB"
		else
			printf 'K|wsl.conf|/etc/wsl.conf|%s|absent\n' "$nm"
		fi
	done
	# Kali probe (K2): one -u root batch per running kali*-named distro, in
	# parallel like the wsl.conf reads. Stopped candidates stay "unknown":
	# starting one to check would change what we only mean to observe.
	local kprobe=$KALI_PROBE kany=0
	for ((i = 0; i < ${#RG_NAME[@]}; i++)); do
		nm=${RG_NAME[$i]}
		[[ -n $nm ]] || continue
		kali_name "$nm" || continue
		[[ $runs == *" $nm "* ]] || continue
		if [[ -n $FX ]]; then
			wsl_run "kali.$nm" :
		else
			kany=1
			nt_nopc wsl.exe -d "$nm" -u root -e sh -c "$kprobe" >"$TD/kali.$nm" 2>/dev/null &
		fi
	done
	((kany)) && kali_vcx
	wait
	for ((i = 0; i < ${#RG_NAME[@]}; i++)); do
		nm=${RG_NAME[$i]}
		[[ -n $nm && -s $TD/kali.$nm ]] || continue
		parse_kali_probe "$TD/kali.$nm" "${RG_UID[$i]}"
		if [[ $PV_OSID == kali ]]; then
			printf 'Y|%s|yes|%s|%s|%s|%s|%s|%s|%s\n' "$nm" "$PV_OSVER" "$PV_KUSER" \
				"$PV_KEX" "$PV_KEXV" "$PV_KSWIN" "$PV_KSSL" "$PV_KSESM"
		else
			printf 'Y|%s|no|||||||\n' "$nm"
		fi
	done
	rm -rf -- "$TD"
	return 0
}

scan_apply() { # stdin: scan_job output
	local line tag a b c d e f g h i j got=0 k
	D_NAME=() D_STATE=() D_VER=() D_DEF=() D_RUN=() D_BASE=() D_VHD=()
	D_KB=() D_FREE=() D_TOT=() D_UID=() D_FLAGS=() D_OWNER=()
	D_KALI=() D_KOSVER=() D_KUSER=() D_KEX=() D_KEXV=() D_KSWIN=() D_KSSL=() D_KSESM=()
	K_NAME=() K_PATH=() K_DI=() K_ST=() K_BODY=()
	D_EXT=() D_EKB=() D_MEM=() D_IN=() D_GKB=() D_GDAY=() D_HIST=()
	D_XST=() D_XSC=() D_XDIR=() D_XKEEP=() D_XEV=() D_XAGE=() D_XRC=() D_XTX=()
	HOST_KB="" HOST_CPU="" VM_KB="" VM_AV="" VM_CPU=""
	WSL=ok WSL_ERR="" WSL_DEFVER="" PF_FREE="" PF_TOT=""
	while IFS= read -r line; do
		tag=${line%%|*}
		if [[ $tag == B ]]; then
			# B|row|text : the text is the rest of the line, | and all
			line=${line#B|}
			a=${line%%|*}
			[[ $a == *[!0-9]* || -z $a || -z ${K_ST[a]+x} ]] || K_BODY[a]+="${line#*|}"$'\n'
			continue
		fi
		IFS="|" read -r tag a b c d e f g h i j <<<"$line"
		case $tag in
		E) WSL=$a WSL_ERR=$b got=1 ;;
		W) WVER=$a KVER=$b WCONF=$c WSL_DEFVER=$d got=1 ;;
		D)
			D_NAME+=("$a")
			D_STATE+=("$b")
			D_VER+=("$c")
			D_DEF+=("${d:-0}")
			D_RUN+=("${e:-0}")
			D_BASE+=("$f")
			D_VHD+=("$g")
			D_UID+=("$h")
			D_FLAGS+=("$i")
			D_OWNER+=("$j")
			D_KB+=("")
			D_FREE+=("")
			D_TOT+=("")
			# Kali verdict defaults here; a Y row (K2) overwrites them.
			if kali_name "$a"; then
				D_KALI+=("unknown")
			else
				D_KALI+=("no")
			fi
			D_KOSVER+=("") D_KUSER+=("") D_KEX+=("no") D_KEXV+=("")
			D_KSWIN+=(0) D_KSSL+=(0) D_KSESM+=(0)
			D_EXT+=("") D_EKB+=("") D_MEM+=("") D_IN+=("") D_GKB+=("") D_GDAY+=("") D_HIST+=("")
			D_XST+=("") D_XSC+=("") D_XDIR+=("") D_XKEEP+=("") D_XEV+=("") D_XAGE+=("") D_XRC+=("") D_XTX+=("")
			;;
		H) HOST_KB=$a HOST_CPU=$b ;;
		X | M | G | P)
			for ((k = 0; k < ${#D_NAME[@]}; k++)); do
				[[ ${D_NAME[$k]} == "$a" ]] || continue
				case $tag in
				X) D_EXT[k]=$b ;;
				M)
					[[ -n $b ]] && VM_KB=$b VM_AV=$c VM_CPU=$d
					D_MEM[k]=$e D_IN[k]=$f
					;;
				G) D_GKB[k]=$b D_GDAY[k]=$c D_HIST[k]=$d ;;
				P) D_XST[k]=$b D_XSC[k]=$c D_XDIR[k]=$d D_XKEEP[k]=$e D_XEV[k]=$f D_XAGE[k]=$g D_XRC[k]=$h D_XTX[k]=$i ;;
				esac
			done
			;;
		Z)
			for ((k = 0; k < ${#D_VHD[@]}; k++)); do
				[[ ${D_VHD[$k]} == "$a" ]] && D_KB[k]=$b
				[[ ${D_EXT[$k]} == "$a" ]] && D_EKB[k]=$b
			done
			;;
		F)
			for ((k = 0; k < ${#D_BASE[@]}; k++)); do
				[[ ${D_BASE[$k]} == "$a" ]] && D_FREE[k]=$b D_TOT[k]=$c
			done
			[[ -n $WCONF && $a == "${WCONF%/*}" ]] && PF_FREE=$b PF_TOT=$c
			;;
		K)
			# a=name b=path c=distro name or -1 d=state
			k=-1
			if [[ $c != -1 ]]; then
				for ((f = 0; f < ${#D_NAME[@]}; f++)); do [[ ${D_NAME[$f]} == "$c" ]] && k=$f; done
				a="wsl.conf · $c"
			fi
			K_NAME+=("$a")
			K_PATH+=("$b")
			K_DI+=("$k")
			K_ST+=("$d")
			K_BODY+=("")
			;;
		Y)
			# a=name b=verdict c=osver d=user e=kex f=kexver g=swin h=ssl i=sesm
			[[ $b == yes || $b == no ]] || continue
			for ((k = 0; k < ${#D_NAME[@]}; k++)); do
				[[ ${D_NAME[$k]} == "$a" ]] || continue
				D_KALI[k]=$b D_KOSVER[k]=$c D_KUSER[k]=$d D_KEX[k]=$e D_KEXV[k]=$f
				[[ $g == 1 ]] && D_KSWIN[k]=1
				[[ $h == 1 ]] && D_KSSL[k]=1
				[[ $i == 1 ]] && D_KSESM[k]=1
			done
			;;
		esac
	done
	((got)) || return 1
	ws_limits "${K_BODY[0]:-}"
	return 0
}

# --- Job control ------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="asking wsl.exe…"
	JOB=scan
	((UI_ACTIVE)) && render # paint before forking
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
			toast "could not read the WSL setup — press r to retry" "$RE"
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
state_code() { # distro index -> SC (g running, y changing, d stopped)
	SC=d
	((D_RUN[$1])) && SC=g
	case ${D_STATE[$1]} in Installing | Converting | Uninstalling) SC=y ;; esac
}

disk_code() { # distro index -> SC (y when its drive is under 10 % free)
	SC=g
	[[ -n ${D_FREE[$1]} && -n ${D_TOT[$1]} ]] && ((D_TOT[$1] > 0 && D_FREE[$1] * 10 < D_TOT[$1])) && SC=y
	[[ -z ${D_KB[$1]} ]] && SC=d
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(DISTRO STATE VERSION DISK:7:r MEMORY:7:r "DRIVE FREE:10:r" "MANAGED BY:16" FOLDER:60) ;;
	1) COLH=(DISTRO SIZE DRIVE "DRIVE FREE:10:r" GROWTH:20 STATE:10 FILE:60) ;;
	2) COLH=("CONFIG FILE" STATE "" KEYS:4:r PATH:60) ;;
	3) COLH=(DISTRO STATE VERSION RELEASE:10 USER:14 WIN-KEX:14 DISK:7:r) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 a="" b="" c="" n l
	((i >= 0)) || return 0
	if ((SHEET == 2)); then
		n=0
		while IFS= read -r l; do
			[[ $l == [\#\;]* || $l != *=* ]] || n=$((n + 1))
		done <<<"${K_BODY[i]}"
		((n)) && a=$n
		ROWC=("$a" "${K_PATH[i]}")
		return 0
	fi
	[[ -n ${D_KB[i]} ]] && kb_human "${D_KB[i]}" && a=$KBH
	[[ ${D_FREE[i]} =~ ^[0-9]+$ ]] && kb_human "${D_FREE[i]}" && b=$KBH
	case $SHEET in
	0)
		[[ -n ${D_MEM[i]:-} ]] && kb_human "${D_MEM[i]}" && c=$KBH
		ROWC=("$a" "$c" "$b" "${D_OWNER[i]}" "${D_BASE[i]}")
		;;
	1)
		ws_grown "$i"
		ROWC=("$b" "$WG_T" "${D_STATE[i]}" "${D_VHD[i]}")
		;;
	3)
		b=""
		[[ ${D_KEX[i]:-} == yes ]] && b=${D_KEXV[i]:-installed}
		ROWC=("${D_KOSVER[i]:-}" "${D_KUSER[i]:-}" "$b" "$a")
		;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i aux st up lo=abcdefghijklmnopqrstuvwxyz n=0 cand=0 nocase=0
	for ((i = 0; i < ${#D_VHD[@]}; i++)); do [[ -n ${D_VHD[$i]} ]] && n=$((n + 1)); done
	for ((i = 0; i < ${#D_KALI[@]}; i++)); do [[ ${D_KALI[$i]} != no ]] && cand=$((cand + 1)); done
	CNT=("${#D_NAME[@]}" "$n" "${#K_NAME[@]}" "$cand")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if [[ $WSL == ok ]]; then
		case $SHEET in
		0)
			for ((i = 0; i < ${#D_NAME[@]}; i++)); do
				state_code "$i"
				aux="v${D_VER[$i]}"
				((D_DEF[i])) && aux+=" def"
				case ${D_KALI[$i]:-no} in
				yes) aux+=" kali" ;;
				unknown) aux+=" kali?" ;;
				esac
				add_row "$i" "${D_NAME[$i]}" "${D_STATE[$i]}" "$SC" "$aux" \
					"${D_NAME[$i]} ${D_STATE[$i]} v${D_VER[$i]} ${D_OWNER[$i]} kali ${D_KALI[$i]:-no} ${D_KOSVER[$i]:-}"
			done
			;;
		1)
			for ((i = 0; i < ${#D_NAME[@]}; i++)); do
				[[ -n ${D_VHD[$i]} ]] || continue
				disk_code "$i"
				st="?"
				if [[ -n ${D_KB[$i]} ]]; then
					kb_human "${D_KB[$i]}"
					st=$KBH
				fi
				aux=${D_VHD[$i]#/cygdrive}
				aux=${aux:1:1}
				up=${lo%%"$aux"*}
				((${#up} < 26)) && aux=${UPC:${#up}:1}
				add_row "$i" "${D_NAME[$i]}" "$st" "$SC" "${aux}:" "${D_NAME[$i]} ${D_VHD[$i]}"
			done
			;;
		2)
			for ((i = 0; i < ${#K_NAME[@]}; i++)); do
				SC=d
				[[ ${K_ST[$i]} == present ]] && SC=g
				st=${K_ST[$i]}
				[[ $st == unread ]] && st=stopped
				((K_DI[i] < 0 && ${#WC_BAD[@]})) && SC=y
				add_row "$i" "${K_NAME[$i]}" "$st" "$SC" "" "${K_NAME[$i]} ${K_BODY[$i]}"
			done
			;;
		3)
			for ((i = 0; i < ${#D_NAME[@]}; i++)); do
				[[ ${D_KALI[$i]:-no} != no ]] || continue
				state_code "$i"
				aux="v${D_VER[$i]} kali"
				((D_DEF[i])) && aux+=" def"
				add_row "$i" "${D_NAME[$i]}" "${D_STATE[$i]}" "$SC" "$aux" \
					"${D_NAME[$i]} ${D_STATE[$i]} kali ${D_KALI[$i]} ${D_KOSVER[$i]:-} ${D_KUSER[$i]:-} win-kex ${D_KEX[$i]:-}"
			done
			if ((cand == 0)); then
				add_row -1 "no Kali distro" "press I to install Kali" h "" "no kali distro install"
			fi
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

prim_label() { # -> PRIM, what Enter does for the selection
	if [[ $WSL != ok ]]; then
		PRIM=retry
		return
	fi
	if ! sel_gi; then
		PRIM=refresh
		((SHEET == 0)) && PRIM="import a .tar"
		((SHEET == 3)) && PRIM="install Kali"
		return
	fi
	case $SHEET in
	0) PRIM="open a shell" ;;
	1) PRIM="open the folder" ;;
	2) PRIM=edit ;;
	3)
		if kali_uninit "$GI"; then PRIM="create the Kali user"; else PRIM="open a shell"; fi
		;;
	esac
}

# --- Detail panes -----------------------------------------------------------
det_missing() {
	case $WSL in
	pending)
		det_head "WSL"
		DL+=("${TX}Reading the WSL setup…${R}")
		;;
	other)
		det_head "Windows only"
		dl_wrap "$TX" "WSL (Windows Subsystem for Linux) is a Windows feature. Run the toolbox in Git Bash on Windows to manage its distros."
		;;
	*)
		det_head "WSL not found"
		dl_wrap "$TX" "${WSL_ERR:-wsl.exe did not answer.}"
		DL+=("")
		DL+=("${DI}install   wsl --install   (administrator)${R}")
		DL+=("${DI}docs      learn.microsoft.com/windows/wsl${R}")
		;;
	esac
}

kali_preflight() { # name -> PF_TEXT ("ok|…"/"warn|…"/"fail|…"), PF_FAIL, PF_ARCH
	# Read-only install doctor (K4): scan data + process arch only, never a
	# command run. Remedies are shown as text; nothing here elevates,
	# updates WSL, or touches a distro.
	local nm=$1 i arch taken=0
	PF_TEXT=() PF_FAIL=0 PF_ARCH=""
	if [[ $WSL != ok ]]; then
		PF_TEXT+=("fail|WSL is not available here — ${WSL_ERR:-wsl.exe did not answer}")
		PF_FAIL=1
		return 0
	fi
	if [[ -z $WVER ]]; then
		PF_TEXT+=("warn|WSL version unknown (wsl --version gave no number)")
	elif [[ ${WVER%%.*} =~ ^[0-9]+$ ]] && ((${WVER%%.*} >= 2)); then
		PF_TEXT+=("ok|WSL $WVER")
	else
		PF_TEXT+=("warn|WSL $WVER is old — wsl --update may be needed for .wsl installs")
	fi
	case $WSL_DEFVER in
	2) PF_TEXT+=("ok|new distros default to WSL 2") ;;
	1)
		PF_TEXT+=("fail|default is WSL 1 — run: wsl --set-default-version 2 (existing WSL 1 $nm: wsl --set-version $nm 2)")
		PF_FAIL=$((PF_FAIL + 1))
		;;
	*) PF_TEXT+=("warn|default WSL version unread — wsl --status should say: Default Version: 2") ;;
	esac
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		if [[ ${D_NAME[$i]} == "$nm" ]]; then
			PF_TEXT+=("fail|$nm already exists — unregister it first (never overwrite an install method)")
			PF_FAIL=$((PF_FAIL + 1))
			taken=1
			break
		fi
	done
	((taken)) || PF_TEXT+=("ok|name $nm is free")
	if [[ $PF_FREE =~ ^[0-9]+$ ]]; then
		kb_human "$PF_FREE"
		if ((PF_FREE >= 8388608)); then
			PF_TEXT+=("ok|install drive has $KBH free")
		else
			PF_TEXT+=("warn|only $KBH free on the install drive — Kali + Win-KeX need several GB")
		fi
	else
		PF_TEXT+=("warn|free space on the install drive is unknown (the scan got no df reading)")
	fi
	arch=${PROCESSOR_ARCHITECTURE:-${PROCESSOR_ARCHITEW6432:-}}
	case $arch in
	AMD64 | x86) PF_ARCH=amd64 ;;
	ARM64) PF_ARCH=arm64 ;;
	esac
	if [[ -n $PF_ARCH ]]; then
		PF_TEXT+=("ok|architecture $arch — image kali-linux-*-wsl-rootfs-$PF_ARCH.wsl")
	else
		PF_TEXT+=("warn|CPU architecture unknown — the install step will ask (amd64/arm64)")
	fi
	return 0
}

det_empty() {
	local i
	if [[ -n $QUERY ]]; then
		DL+=("${DI}nothing matches “${QUERY}”${R}")
		DL+=("")
		DL+=("${TX}Try another word, or press${R} ${B}Esc${R}")
		DL+=("${TX}to clear the search.${R}")
		return
	fi
	case $SHEET in
	0)
		DL+=("${DI}no distros${R}")
		DL+=("")
		dl_wrap "$TX" "Install one with wsl --install -d Ubuntu (wsl --list --online shows the choices), or import a .tar you have."
		DL+=("")
		dl_keys "I|import a .tar"
		;;
	1)
		DL+=("${DI}no WSL 2 disks${R}")
		DL+=("")
		dl_wrap "$TX" "WSL 1 distros keep their files in a folder, not a .vhdx disk."
		;;
	2) DL+=("${DI}no config${R}") ;;
	3)
		DL+=("${DI}no Kali distro found${R}")
		DL+=("")
		dl_wrap "$TX" "Press I to install Kali Linux here as WSL 2 — from the Microsoft Store/web (wsl --install) or the verified kali.download .wsl image."
		kali_preflight kali-linux
		DL+=("")
		DL+=("${DI}install check${R}")
		for ((i = 0; i < ${#PF_TEXT[@]}; i++)); do
			case ${PF_TEXT[i]%%|*} in
			ok) dl_wrap "$GR" "✔ ${PF_TEXT[i]#*|}" ;;
			warn) dl_wrap "$YE" "! ${PF_TEXT[i]#*|}" ;;
			*) dl_wrap "$RE" "✗ ${PF_TEXT[i]#*|}" ;;
			esac
		done
		((PF_FAIL)) && dl_wrap "$YE" "Fix the ✗ lines first — install stays off until then."
		;;
	esac
}

flags_text() { # flags -> FT (WSL_DISTRIBUTION_FLAGS: 1 interop, 2 PATH, 4 drives)
	local f=${1:-}
	FT=""
	[[ -n $f && $f != *[!0-9]* ]] || return 0
	((f & 1)) && FT+="interop · "
	((f & 2)) && FT+="Windows PATH · "
	((f & 4)) && FT+="drive mounts · "
	FT=${FT% · }
	[[ -n $FT ]] || FT=none
}

kali_w_label() { # [distro index] -> KWL, what w does (default: the selection)
	local i=${1:-}
	KWL="install Win-KeX"
	[[ -n $i ]] || { sel_gi && i=$GI; }
	[[ -n $i && ${D_KEX[$i]:-no} == yes ]] && KWL="open Win-KeX GUI"
	return 0
}

kali_uninit() { # distro index -> 0 when a Kali candidate likely still needs first-run setup
	local i=$1 u=${D_KUSER[$1]:-}
	[[ ${D_KALI[$i]:-no} != no ]] || return 1
	[[ ${D_UID[$i]:-} == 0 ]] || return 1
	[[ -z $u || $u == root ]]
}

det_kali_fields() { # distro index : the Kali/Win-KeX lines (sheets 01 + 04)
	local i=$1 st
	case ${D_KALI[$i]:-no} in
	yes)
		st="Kali Linux${D_KOSVER[$i]:+ ${D_KOSVER[$i]}}"
		det_field kali "$st"
		[[ -n ${D_KUSER[$i]} ]] && det_field "user" "${D_KUSER[$i]} (default)"
		if [[ ${D_KEX[$i]} == yes ]]; then
			st="installed${D_KEXV[$i]:+ v${D_KEXV[$i]}}"
			det_field "win-kex" "$st"
			st=""
			((D_KSWIN[i])) && st+="window "
			((D_KSSL[i])) && st+="seamless "
			((D_KSESM[i])) && st+="enhanced "
			st=${st% }
			[[ -n $st ]] && det_field "sessions" "$st running" || det_field "sessions" "none running"
			[[ $KH_ARCH == arm64 ]] && det_field "default session" "enhanced (ESM) — --ip added"
			dl_wrap "$DI" "Win-KeX allows a root and a user session at once; first launch may ask Windows to allow VcXsrv/pulseaudio — allow them, the tool never pre-allows."
			[[ $KH_ARCH == arm64 ]] && dl_wrap "$DI" "On ARM64, ESM is the default and gets --ip; re-enter the RDP password after a reboot."
		else
			det_field "win-kex" "not installed"
		fi
		;;
	unknown)
		det_field kali "candidate (unconfirmed)"
		dl_wrap "$DI" "Start ${D_NAME[$i]} to confirm it is Kali Linux and read its Win-KeX state."
		;;
	esac
	if kali_uninit "$i"; then
		det_field setup "no user yet — Enter creates it"
		[[ ${D_KALI[$i]} == yes ]] && dl_wrap "$DI" "First run: Kali asks for a new UNIX user and password in its own prompt."
	fi
}

det_disk_fields() { # distro index : folder, .vhdx size and host-drive meter
	local i=$1 st
	[[ -n ${D_BASE[$i]} ]] && det_field folder "${D_BASE[$i]}"
	if [[ -n ${D_VHD[$i]} ]]; then
		st=${D_VHD[$i]##*/}
		if [[ -n ${D_KB[$i]} ]]; then
			kb_human "${D_KB[$i]}"
			st+=" · $KBH"
		fi
		det_field disk "$st"
		if [[ ${D_FREE[$i]} =~ ^[0-9]+$ && ${D_TOT[$i]} =~ ^[0-9]+$ ]] && ((D_TOT[i] > 0 && D_FREE[i] <= D_TOT[i])); then
			kb_human "${D_FREE[$i]}"
			st=y
			((D_FREE[i] * 10 < D_TOT[i])) || st=""
			det_meter_row drive $(((D_TOT[i] - D_FREE[i]) * 100 / D_TOT[i])) "$KBH free" "$st"
		fi
	fi
}

det_shell_keys() { # [index [kali]] : the generic distro keys (sheets 01 + 04)
	local i=${1:-0} kali=${2:-}
	local -a keys=()
	cta_mark
	dl_cta "$SC" "${D_STATE[$i]}" "open a shell"
	if ((D_RUN[i])); then
		keys=("t|terminate" "D|default" "E|export" "A|scheduled export" "d|unregister" "K|shutdown")
	else
		keys=("t|start" "D|default" "E|export" "A|scheduled export" "d|unregister" "c|compact")
	fi
	[[ $kali == kali ]] && {
		kali_w_label "$i"
		keys+=("w|$KWL" "W|uninstall Win-KeX" "p|WT profile" "P|remove WT profile")
		kali_sessions_armed "$i" && keys+=("S|Win-KeX sessions")
	}
	((D_VER[i] == 1)) && keys+=("u|upgrade to 2")
	keys+=("m|move")
	dl_keys "${keys[@]}"
}

det_distro() {
	local i=$1 st
	det_head "${D_NAME[$i]}"
	state_code "$i"
	det_state "$SC" "${D_STATE[$i]}"
	det_field version "WSL ${D_VER[$i]}"
	((D_DEF[i])) && det_field default "yes (wsl.exe with no -d)"
	det_kali_fields "$i"
	if [[ -n ${D_OWNER[$i]} ]]; then
		det_field managed "by ${D_OWNER[$i]}"
		dl_wrap "$YE" "Stopping or removing it breaks ${D_OWNER[$i]}."
	fi
	det_disk_fields "$i"
	det_use "$i"
	if [[ -n ${D_UID[$i]} ]]; then
		st=${D_UID[$i]}
		[[ $st == 0 ]] && st+=" (root)"
		det_field uid "$st"
	fi
	flags_text "${D_FLAGS[$i]}"
	[[ -n $FT ]] && det_field flags "$FT"
	det_shell_keys "$i"
}

det_kali() { # sheet 04 : the candidate distro, Kali-first
	local i=$1
	det_head "${D_NAME[$i]}"
	state_code "$i"
	det_state "$SC" "${D_STATE[$i]}"
	det_kali_fields "$i"
	det_field version "WSL ${D_VER[$i]}"
	((D_DEF[i])) && det_field default "yes (wsl.exe with no -d)"
	if [[ -n ${D_OWNER[$i]} ]]; then
		det_field managed "by ${D_OWNER[$i]}"
		dl_wrap "$YE" "Stopping or removing it breaks ${D_OWNER[$i]}."
	fi
	det_disk_fields "$i"
	det_use "$i"
	det_shell_keys "$i" kali
}

det_drive() { # distro index : the host drive as this .vhdx, the rest in use and free
	local i=$1 kb=${D_KB[$1]} fr=${D_FREE[$1]} tt=${D_TOT[$1]} oth b c
	[[ $fr =~ ^[0-9]+$ && $tt =~ ^[0-9]+$ ]] && ((tt > 0 && fr <= tt)) || return 0
	[[ $kb =~ ^[0-9]+$ ]] || kb=0
	oth=$((tt - fr - kb))
	((oth < 0)) && oth=0 kb=$((tt - fr))
	kb_human "$oth"
	b=$KBH
	kb_human "$fr"
	c=$KBH
	((fr * 10 < tt)) && c+=" (low)"
	det_stack drive "this disk|$kb|a" "other|$oth|d|$b" "free|$fr|g|$c"
}

det_all_disks() { # distro index : every .vhdx on one scale, the selected one in the accent
	local i=$1 k c n=0
	local -a it=()
	for ((k = 0; k < ${#D_NAME[@]}; k++)); do
		[[ -n ${D_VHD[$k]} && ${D_KB[$k]:-} =~ ^[0-9]+$ ]] || continue
		c=c
		((k == i)) && c=a
		kb_human "${D_KB[$k]}"
		it+=("${D_NAME[$k]}|${D_KB[$k]}|$KBH|$c")
		n=$((n + 1))
	done
	((n > 1)) || return 0
	det_sub "all disks"
	det_bars 0 "${it[@]}"
}

det_disk() {
	local i=$1 st run=stopped
	det_head "${D_VHD[$i]##*/} · ${D_NAME[$i]}"
	disk_code "$i"
	if [[ -n ${D_KB[$i]} ]]; then
		kb_human "${D_KB[$i]}"
		det_state "$SC" "$KBH on the host"
	else
		det_state d "size unknown"
	fi
	det_field file "${D_VHD[$i]}"
	((D_RUN[i])) && run=running
	det_field distro "${D_NAME[$i]} ($run)"
	det_inside "$i"
	det_use "$i"
	if [[ -n ${D_FREE[$i]} ]]; then
		kb_human "${D_TOT[$i]:-0}"
		det_sub "host drive · $KBH"
		det_drive "$i"
	fi
	det_all_disks "$i"
	DL+=("")
	dl_wrap "$DI" "A .vhdx grows as files are written and does not shrink on its own; c compacts it (elevated shell, WSL shut down first)."
	cta_mark
	dl_cta "$SC" "${D_NAME[$i]}" "open the folder"
	dl_keys "c|compact" "E|export" "A|scheduled export" "K|shutdown"
}

det_config() {
	local i=$1 l code=d
	det_head "${K_NAME[$i]}"
	case ${K_ST[$i]} in
	present) det_state g "present" ;;
	absent) det_state d "absent — defaults apply" ;;
	*) det_state d "distro stopped — not read" ;;
	esac
	det_field file "${K_PATH[$i]}"
	if ((K_DI[i] < 0)); then
		dl_wrap "$DI" "Global settings for the WSL 2 VM (memory, processors, networking). Changes apply after K (wsl --shutdown)."
		det_limits
	else
		dl_wrap "$DI" "Settings inside the distro (boot, automount, default user). Changes apply after the distro restarts (t twice)."
		[[ ${K_ST[$i]} == unread ]] && dl_wrap "$DI" "Reading it would start the distro; e opens it (and starts it)."
	fi
	if [[ -n ${K_BODY[$i]} ]]; then
		DL+=("")
		# Each [section] becomes a section rule, its keys the rows under it;
		# comments are dim. The file is outside text: cleaned and fitted.
		while IFS= read -r l; do
			l=${l%$'\r'}
			[[ -n $l ]] || continue
			ctl_clean l "$l"
			if [[ $l == \[* ]]; then
				fit_to l "$l" $((DET_W - 3))
				det_sub "${l%"${l##*[! ]}"}"
				continue
			fi
			fit_to l "$l" "$DET_W"
			if [[ $l == [\#\;]* ]]; then DL+=("${DI}${l}${R}"); else DL+=("${TX}${l}${R}"); fi
		done <<<"${K_BODY[$i]}"
	fi
	cta_mark
	[[ ${K_ST[$i]} == present ]] && code=g
	dl_cta "$code" "${K_ST[$i]}" "edit"
	dl_keys "v|view" "K|shutdown"
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $WSL != ok ]]; then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_distro "$GI" ;;
	1) det_disk "$GI" ;;
	2) det_config "$GI" ;;
	3) det_kali "$GI" ;;
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0)
		KK=("t|start/stop" "D|default" "E|export" "A|scheduled export" "I|import" "d|unregister" "K|shutdown" "c|compact" "m|move")
		sel_gi && ((D_VER[GI] == 1)) && KK+=("u|upgrade to 2")
		;;
	1) KK=("c|compact" "E|export" "A|scheduled export" "K|shutdown") ;;
	2) KK=("e|edit" "v|view" "K|shutdown") ;;
	3)
		kali_w_label
		KK=("w|$KWL" "I|install Kali" "U|default user" "W|uninstall Win-KeX" "t|start/stop" "D|default" "E|export" "A|scheduled export" "d|unregister" "K|shutdown" "c|compact" "m|move" "p|WT profile" "P|remove WT profile")
		sel_gi && ((D_VER[GI] == 1)) && KK+=("u|upgrade to 2")
		sel_gi && kali_sessions_armed "$GI" && KK+=("S|Win-KeX sessions")
		;;
	esac
}

sheet_legend() {
	case $SHEET in
	0 | 3)
		ST_C="  ${GR}●${R}${DI} running  ${R}${DI}○ stopped  ${R}${YE}●${R}${DI} changing${R}"
		ST_P="  ● running  ○ stopped  ● changing"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} disk  ${R}${YE}●${R}${DI} drive under 10% free${R}"
		ST_P="  ● disk  ● drive under 10% free"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} present  ${R}${DI}○ absent / not read${R}"
		ST_P="  ● present  ○ absent / not read"
		;;
	esac
}

running_count() { # -> RN
	local i
	RN=0
	for ((i = 0; i < ${#D_RUN[@]}; i++)); do ((D_RUN[i])) && RN=$((RN + 1)); done
}

sheet_counts() {
	running_count
	CNP="${COUNT} shown  ·  ${RN} running"
}

header_right2() { # cols -> H2 / H2P
	case $WSL in
	ok)
		running_count
		H2P="WSL ${WVER:-?}  ·  ${RN} running"
		if ((RN)); then
			H2="${DI}WSL ${WVER:-?}  ·  ${R}${GR}${RN} running${R}"
		else
			H2="${DI}${H2P}${R}"
		fi
		;;
	pending)
		H2P="WSL …"
		H2="${DI}${H2P}${R}"
		;;
	other)
		H2P="Windows only"
		H2="${YE}${H2P}${R}"
		;;
	*)
		H2P="WSL not found"
		H2="${RE}${H2P}${R}"
		;;
	esac
}

empty_msg() {
	case $WSL in
	ok) if [[ -n $QUERY ]]; then EMSG="nothing matches “${QUERY}” — Esc clears"; else EMSG="nothing here"; fi ;;
	pending) EMSG="reading the WSL setup…" ;;
	other) EMSG="WSL is Windows only — nothing to manage here" ;;
	*) EMSG="WSL not found — wsl --install, then press r" ;;
	esac
}

on_return() { start_scan; }

cmd_label() { # cmd... -> SHOWN, as the user would type it
	local w
	[[ $1 == nt_nopc || $1 == wsl_tty ]] && shift
	[[ $1 == wsl.exe ]] && set -- wsl "${@:2}"
	[[ $1 == sc_win_put ]] && set -- schtasks /Create "${@:4}" /TN "$2" /TR "$3"
	[[ $1 == sc_remove ]] && set -- schtasks /Delete /TN "$2"
	SHOWN=""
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
		"${B}g${R} / ${B}G${R}          first / last"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}4${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh"
		""
		"${A}distros${R}        ${B}Enter${R} shell ${DI}·${R} ${B}t${R} start/terminate ${DI}·${R} ${B}D${R} default"
		"               ${B}E${R} export .tar ${DI}·${R} ${B}I${R} import .tar (Kali rootfs too) ${DI}·${R} ${B}d${R} unregister"
		"               ${B}A${R} export on a schedule ${DI}(distros, disks, kali)${R}"
		"${A}disks${R}          ${B}Enter${R} open folder ${DI}·${R} ${B}c${R} compact (elevated)"
		"${A}config${R}         ${B}e${R} edit ${DI}·${R} ${B}v${R} view"
		"${A}KALI${R}           ${B}I${R} install Kali ${DI}·${R} ${B}U${R} default user ${DI}·${R} ${B}Enter${R} create its user"
		"               ${B}w${R} open the Win-KeX GUI (or install it) ${DI}·${R} ${B}S${R} Win-KeX sessions"
		"               ${B}W${R} uninstall Win-KeX ${DI}·${R} ${B}p${R} WT profile ${DI}·${R} ${B}P${R} remove it"
		"               ${B}t${R} start/stop the distro"
		"${A}any sheet${R}      ${B}K${R} shut WSL down (wsl --shutdown)"
		"${A}guards${R}         unregister wants the name typed; stops name"
		"               what is running and who manages it"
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

# --- Actions ----------------------------------------------------------------
need_wsl() { # 0 when WSL answered, else a toast
	[[ $WSL == ok ]] && return 0
	case $WSL in
	pending) toast "still reading the WSL setup…" "$YE" ;;
	other) toast "WSL is Windows only" "$YE" ;;
	*) toast "WSL not found — wsl --install, then press r" "$RE" ;;
	esac
	return 1
}

need_fx_off() { # changes never run while fixtures replay a host
	[[ -z $FX ]] && return 0
	toast "WSL_FIXTURES is set — changes are off" "$YE"
	return 1
}

sel_distro() { # -> DX (distro index) on the distros and disks sheets
	sel_gi || return 1
	case $SHEET in
	0 | 1 | 3) DX=$GI ;;
	2)
		DX=${K_DI[$GI]}
		((DX >= 0)) || {
			toast ".wslconfig belongs to no distro — pick a wsl.conf row or the DISTROS sheet" "$YE"
			return 1
		}
		;;
	esac
}

# mintty (the default Git Bash window) is no console to wsl.exe: interactive
# sessions go through winpty when it is there.
wsl_tty() {
	if [[ ${TERM_PROGRAM:-} == mintty ]] && command -v winpty >/dev/null 2>&1; then
		nt_nopc winpty wsl.exe "$@"
	else
		nt_nopc wsl.exe "$@"
	fi
}

win_path() { # unix path -> WP, its Windows form (cygpath; a fork, actions only)
	WP=$(cygpath -w -- "$1" 2>/dev/null) || WP=$1
}

say_running() { # print what is running (and who manages it) before a stop
	local i any=0
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		((D_RUN[i])) || continue
		any=1
		printf '  %s●%s %s%s\n' "$GR" "$R" "${D_NAME[$i]}" "${D_OWNER[$i]:+   ${YE}(managed by ${D_OWNER[$i]})${R}}"
	done
	((any)) || printf '  %snothing is running%s\n' "$DI" "$R"
	printf '\n'
}

ok_distro_name() { # name : 0 when WSL accepts it as a distro name
	[[ -n $1 && $1 != *[!A-Za-z0-9._-]* && ${#1} -le 64 ]]
}

do_shell() { # Enter on distros
	need_wsl || return
	action_busy && return
	sel_distro || return
	local n=${D_NAME[$DX]}
	need_fx_off || return
	term_open "Shell — $n"
	printf '  %sexit (or Ctrl-D) returns here%s\n\n' "$DI" "$R"
	if run_tty wsl_tty -d "$n" --cd "~"; then
		TERM_NOWAIT=1
		term_close "left $n"
	else
		term_close "the shell in $n ended with an error" "$YE"
	fi
}

do_toggle() { # t : start or terminate
	need_wsl || return
	action_busy && return
	sel_distro || return
	need_fx_off || return
	local n=${D_NAME[$DX]}
	if ! ((D_RUN[DX])); then
		quick "starting $n…" "$n started (WSL stops it again when idle)" nt_nopc wsl.exe -d "$n" -e true
		return
	fi
	term_open "Terminate — $n"
	[[ -n ${D_OWNER[$DX]} ]] && printf '  %s%s is managed by %s: it stops working until the app restarts it.%s\n\n' "$YE" "$n" "${D_OWNER[$DX]}" "$R"
	printf '  %sEvery process in %s ends now; unsaved work in it is lost.%s\n\n' "$DI" "$n" "$R"
	if ! confirm_yes "  Terminate $n? [y/N] "; then
		printf '  cancelled — nothing stopped.\n'
		term_close "terminate cancelled"
		return
	fi
	printf '\n'
	if run_shown nt_nopc wsl.exe --terminate "$n"; then term_close "$n terminated" "$GR"; else term_close "could not terminate $n" "$RE"; fi
}

do_default() { # D
	need_wsl || return
	action_busy && return
	((SHEET == 0 || SHEET == 3)) || {
		not_here D "set the default on the DISTROS or KALI sheet"
		return
	}
	sel_distro || return
	need_fx_off || return
	local n=${D_NAME[$DX]}
	((D_DEF[DX])) && {
		toast "$n is already the default" "$MU"
		return
	}
	quick "setting the default…" "$n is the default distro" nt_nopc wsl.exe --set-default "$n"
}

do_shutdown() { # K : wsl --shutdown
	need_wsl || return
	action_busy && return
	need_fx_off || return
	term_open "Shut WSL down (wsl --shutdown)"
	printf '  Every distro and the WSL 2 VM stop. Running now:\n\n'
	say_running
	if ! confirm_yes "  Shut WSL down? [y/N] "; then
		printf '  cancelled — nothing stopped.\n'
		term_close "shutdown cancelled"
		return
	fi
	printf '\n'
	if run_shown nt_nopc wsl.exe --shutdown; then term_close "WSL shut down" "$GR"; else term_close "wsl --shutdown failed" "$RE"; fi
}

do_export() { # E : to NAME.tar, written as .part and renamed
	need_wsl || return
	action_busy && return
	((SHEET <= 1 || SHEET == 3)) || {
		not_here E "export works on distros, disks and kali"
		return
	}
	sel_distro || return
	need_fx_off || return
	local n=${D_NAME[$DX]} dir f
	term_open "Export — $n"
	ask dir "  Folder for $n.tar: " "$HOME"
	dir=${dir%/}
	[[ $dir == "~" || $dir == "~/"* ]] && dir="$HOME${dir#\~}"
	f="$dir/$n.tar"
	if [[ ! -d $dir ]]; then
		printf '  %s%s is not a folder.%s\n' "$RE" "$dir" "$R"
		term_close "export cancelled" "$YE"
		return
	fi
	if [[ -e $f || -e $f.part ]]; then
		printf '  %s%s already exists — move it away first (export never overwrites).%s\n' "$RE" "$f" "$R"
		term_close "export cancelled" "$YE"
		return
	fi
	((D_RUN[DX])) && printf '  %s%s is running: the export copies it as it is now; t first for a clean snapshot.%s\n' "$DI" "$n" "$R"
	[[ -n ${D_KB[$DX]} ]] && kb_human "${D_KB[$DX]}" && printf '  %sdisk %s — the .tar is about the size of the files in it.%s\n' "$DI" "$KBH" "$R"
	printf '\n'
	win_path "$f.part"
	if run_shown nt_nopc wsl.exe --export "$n" "$WP" && [[ -z $GATE ]] && mv -- "$f.part" "$f"; then
		printf '  saved %s\n' "$f"
		term_close "$n exported to $f" "$GR"
	else
		rm -f -- "$f.part"
		term_close "export of $n failed" "$RE"
	fi
}

do_upgrade() { # u : WSL 1 -> WSL 2 (--set-version, confirmed, background, rescan)
	need_wsl || return
	action_busy && return
	((SHEET == 0 || SHEET == 3)) || {
		not_here u "upgrade works on the DISTROS or KALI sheet"
		return
	}
	sel_distro || return
	need_fx_off || return
	local n=${D_NAME[$DX]} v=${D_VER[$DX]}
	((v == 1)) || {
		toast "$n is already WSL 2" "$MU"
		return
	}
	term_open "Upgrade to WSL 2 — $n"
	[[ -n ${D_OWNER[$DX]} ]] && printf '  %s%s is managed by %s: upgrading it may break the app.%s\n' "$YE" "$n" "${D_OWNER[$DX]}" "$R"
	printf '  %s%s is WSL 1. --set-version rewrites its disk for WSL 2 and restarts it; this takes a while.%s\n' "$DI" "$n" "$R"
	[[ -n ${D_VHD[$DX]} ]] && kb_human "${D_KB[$DX]}" && printf '  %sdisk %s%s\n' "$DI" "$KBH" "$R"
	printf '\n'
	if ! confirm_yes "  Upgrade $n to WSL 2? [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "upgrade cancelled"
		return
	fi
	printf '\n'
	quick "upgrading $n to WSL 2…" "$n is now WSL 2" nt_nopc wsl.exe --set-version "$n" 2
}

move_job() { # name windows-target stop : terminate when asked, then move
	if (($3)); then
		nt_nopc wsl.exe --terminate "$1" || return 1
	fi
	nt_nopc wsl.exe --manage "$1" --move "$2"
}

do_move() { # m : move a distro to another folder (wsl.exe --manage --move)
	need_wsl || return
	action_busy && return
	((SHEET == 0 || SHEET == 3)) || {
		not_here m "move works on the DISTROS or KALI sheet"
		return
	}
	sel_distro || return
	need_fx_off || return
	local n=${D_NAME[$DX]} src=${D_BASE[$DX]:-} dst ddir avail wp stop=0
	term_open "Move — $n"
	[[ -n $src ]] || {
		printf '  %sThis distro has no folder recorded, so there is nowhere to move from.%s\n' "$RE" "$n" "$R"
		term_close "move cancelled" "$YE"
		return
	}
	[[ -n ${D_OWNER[$DX]} ]] && printf '  %s%s is managed by %s: moving it breaks the app until it is re-registered.%s\n' "$YE" "$n" "${D_OWNER[$DX]}" "$R"
	[[ -n ${D_VHD[$DX]} ]] && kb_human "${D_KB[$DX]}" && printf '  %sdisk %s%s\n' "$DI" "$KBH" "$R"
	printf '  %s is in %s.%s\n' "$DI" "$n" "$R"
	printf '  The folder must not exist or be empty; it is created when missing. Nothing is overwritten.\n\n'
	ask dst "  Folder to move $n to: " "${src%/*}"
	dst=${dst%/}
	[[ $dst == "~" || $dst == "~/"* ]] && dst="$HOME${dst#\~}"
	if [[ $dst =~ ^[A-Za-z]:[\\/] ]]; then
		cygpath -u -- "$dst" >/dev/null 2>&1 || {
			printf '  %sCannot read that path: %s%s\n' "$RE" "$dst" "$R"
			term_close "move cancelled" "$YE"
			return
		}
		dst=$(cygpath -u -- "$dst")
	fi
	[[ $dst == /* ]] || dst="$HOME/$dst"
	if [[ -z $dst || $dst == "$src" ]]; then
		printf '  %sThat is not a different folder.%s\n' "$RE" "$R"
		term_close "move cancelled" "$YE"
		return
	fi
	if [[ -e $dst ]]; then
		[[ -d $dst ]] || {
			printf '  %s%s is not a folder.%s\n' "$RE" "$dst" "$R"
			term_close "move cancelled" "$YE"
			return
		}
		[[ -z $(ls -A -- "$dst" 2>/dev/null) ]] || {
			printf '  %s%s is not empty — move refuses to overwrite or merge into it.%s\n' "$RE" "$dst" "$R"
			term_close "move cancelled" "$YE"
			return
		}
	else
		printf '  %s%s does not exist — it will be created%s\n' "$DI" "$dst" "$R"
		[[ -n $GATE ]] || mkdir -p -- "$dst" || {
			printf '  %sCannot create it.%s\n' "$RE" "$R"
			term_close "move cancelled" "$YE"
			return
		}
	fi
	ddir=$dst
	[[ -d $ddir ]] || ddir=${dst%/*}
	if [[ -d $ddir ]]; then
		while read -r _ _ _ avail _ _; do
			[[ $avail =~ ^[0-9]+$ ]] && break
		done < <(df -kP "$ddir" 2>/dev/null)
		if [[ $avail =~ ^[0-9]+$ ]]; then
			kb_human "$avail"
			printf '  %sfree on the destination volume: %s%s\n' "$DI" "$KBH" "$R"
		fi
	fi
	printf '\n'
	if ((D_RUN[DX])); then
		stop=1
		printf '  %s%s is running: --move needs it stopped. Stopping it is the same as t (every process ends).%s\n' "$DI" "$n" "$R"
		if ! confirm_yes "  Stop $n and move it? [y/N] "; then
			printf '  cancelled — nothing changed.\n'
			term_close "move cancelled"
			return
		fi
	fi
	printf '\n'
	win_path "$dst"
	quick "moving $n…" "$n moved to $dst" move_job "$n" "$WP" "$stop"
}

do_import() { # I : a .tar as a new distro
	need_wsl || return
	action_busy && return
	need_fx_off || return
	local f n dir i base=""
	term_open "Import a distro from a .tar"
	pick_file f "$HOME" '*.tar*' || {
		term_close "import cancelled"
		return
	}
	printf '\n  file: %s\n\n' "$f"
	case ${f##*/} in
	[Kk]ali*) printf '  %sA Kali rootfs starts as root: create its user (Enter) and set it as the default (U) on the KALI sheet.%s\n\n' "$DI" "$R" ;;
	esac
	n=${f##*/}
	n=${n%%.tar*}
	kali_name "$n" && n=kali-linux # K13: Kali's rootfs is named like the store distro
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		[[ ${D_NAME[$i]} == "$n" && $n == kali-linux ]] && n=${f##*/} && n=${n%%.tar*}
	done
	ok_distro_name "$n" || n=""
	ask n "  Distro name: " "$n"
	if ! ok_distro_name "$n"; then
		printf '  %sA name is letters, digits, . - _ (no spaces).%s\n' "$RE" "$R"
		term_close "import cancelled" "$YE"
		return
	fi
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		[[ ${D_NAME[$i]} == "$n" ]] || continue
		printf '  %s%s already exists.%s\n' "$RE" "$n" "$R"
		term_close "import cancelled" "$YE"
		return
	done
	if [[ -n ${USERPROFILE:-} ]]; then
		w2u "$USERPROFILE"
		base="$WU/WSL/$n"
	else
		base="$HOME/WSL/$n"
	fi
	ask dir "  Install folder: " "$base"
	dir=${dir%/}
	if [[ -e $dir && -n $(ls -A -- "$dir" 2>/dev/null) ]]; then
		printf '  %s%s is not empty — pick an empty or new folder.%s\n' "$RE" "$dir" "$R"
		term_close "import cancelled" "$YE"
		return
	fi
	[[ -n $GATE ]] || mkdir -p -- "$dir" || {
		term_close "cannot create $dir" "$RE"
		return
	}
	win_path "$dir"
	local wd=$WP
	win_path "$f"
	printf '\n'
	if run_shown nt_nopc wsl.exe --import "$n" "$wd" "$WP"; then
		term_close "$n imported" "$GR"
	else
		term_close "import of $n failed" "$RE"
	fi
}

kali_install_check() { # form check -> kn kd kw kl
	local i
	ok_distro_name "$kn" || {
		form_bad kn "a distro name: letters, digits, . - _ (no spaces), up to 64 chars"
		return 1
	}
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		[[ ${D_NAME[$i]} == "$kn" ]] || continue
		form_bad kn "$kn already exists — unregister it first"
		return 1
	done
	kd=${kd%/}
	[[ -n $kd && $kd != / ]] || {
		form_bad kd "an install folder (empty or new)"
		return 1
	}
	if [[ -e $kd && -n $(ls -A -- "$kd" 2>/dev/null) ]]; then
		form_bad kd "$kd is not empty — pick an empty or new folder"
		return 1
	fi
}

kali_install_live() { # form live: method fields + the exact command being built
	local extra=""
	if [[ $km == ".wsl file" ]]; then
		form_off kw 1
		form_off ka 0
		form_note "Downloads the Kali .wsl image from kali.download, verifies its SHA-256, then installs from the verified cache."
	else
		form_off kw 0
		form_off ka 1
		[[ $kw == y ]] && extra+=" --web-download"
	fi
	[[ $kl != y ]] && extra+=" --no-launch"
	if [[ $km == ".wsl file" ]]; then
		form_note "Runs: wsl.exe --install --from-file <cached image> --name $kn --location $kd$extra"
	else
		form_note "Runs: wsl.exe --install -d kali-linux --name $kn --location $kd --version 2$extra"
	fi
	[[ $kl == y ]] && form_note "Launching right away runs Kali's first-run user creation on the terminal."
	return 0
}

do_kali_install() { # I on the KALI sheet : method A (wsl --install, K5) + B (.wsl file, K6)
	need_wsl || return
	action_busy && return
	need_fx_off || return
	local kn=kali-linux kd km="store" ka="" kw=n kl=n base="" i wd disp=""
	local surl="https://kali.download/wsl-images/current" ihash="" ifile="" hl fl part="" img="" imgw="" reuse=0 inst_ok=0
	local -a kargs=()
	if [[ -n ${USERPROFILE:-} ]]; then
		w2u "$USERPROFILE"
		base="$WU/WSL/kali-linux"
	else
		base="$HOME/WSL/kali-linux"
	fi
	kd=$base
	kali_preflight kali-linux # seeds PF_ARCH for the form default (read-only)
	term_open "Install Kali Linux (WSL 2)"
	form_new
	form_add km "install from" pick "store" "store = wsl --install; .wsl file = kali.download image" "store|.wsl file"
	form_add kn "distro name" text "$kn" "default kali-linux"
	form_add kd "install folder" text "$kd" "empty or new folder"
	form_add ka "image architecture" pick "$PF_ARCH" "" "amd64|arm64"
	form_add kw "download from the web" yn n "instead of the Microsoft Store (--web-download)"
	form_add kl "launch right away" yn n "create the Kali user in the same step"
	form_run "Install Kali" kali_install_check kali_install_live || {
		term_close "install cancelled"
		return
	}
	kali_preflight "$kn"
	if ((PF_FAIL)); then
		printf '\n'
		for ((i = 0; i < ${#PF_TEXT[@]}; i++)); do
			[[ ${PF_TEXT[i]%%|*} == fail ]] && printf '  %s✗ %s%s\n' "$RE" "${PF_TEXT[i]#*|}" "$R"
		done
		term_close "install cancelled — fix the ✗ lines above (the KALI detail shows the same check)" "$YE"
		return
	fi
	for ((i = 0; i < ${#PF_TEXT[@]}; i++)); do
		[[ ${PF_TEXT[i]%%|*} == warn ]] && printf '  %s! %s%s\n' "$YE" "${PF_TEXT[i]#*|}" "$R"
	done
	gate "install $kn into $kd" || {
		term_close
		return
	}
	mkdir -p -- "$kd" || {
		term_close "cannot create $kd" "$RE"
		return
	}
	win_path "$kd"
	wd=$WP
	if [[ $km == ".wsl file" ]]; then
		# Method B (K6): resolve + verify the image before anything installs.
		# The sums file is remote data: hash and filename must match strict
		# patterns before either is used as a URL or a path.
		kali_cache_dir
		mkdir -p -- "$KCD" || {
			term_close "cannot create $KCD" "$RE"
			return
		}
		if ! curl -fsSL -- "$surl/SHA256SUMS" >"$KCD/SHA256SUMS.tmp" 2>/dev/null; then
			term_close "could not fetch $surl/SHA256SUMS (network?)" "$RE"
			return
		fi
		mv -- "$KCD/SHA256SUMS.tmp" "$KCD/SHA256SUMS"
		while IFS= read -r hl || [[ -n $hl ]]; do
			hl=${hl%$'\r'}
			ihash=${hl%%[[:space:]]*}
			fl=${hl#"$ihash"}
			fl=${fl#"${fl%%[![:space:]]*}"}
			fl=${fl#\*}
			[[ $fl == *"-wsl-rootfs-$ka.wsl" ]] || continue
			ifile=$fl
			break
		done <"$KCD/SHA256SUMS"
		if [[ -z $ifile || ! $ihash =~ ^[0-9a-f]{64}$ || ! $ifile =~ ^kali-linux-[0-9A-Za-z.]+-wsl-rootfs-(amd64|arm64)\.wsl$ ]]; then
			term_close "no trustworthy $ka .wsl entry in SHA256SUMS — nothing downloaded" "$RE"
			return
		fi
		img="$KCD/$ifile"
		part="$img.part"
		if [[ -f $img ]] && kali_sha256 "$img" && [[ $KH == "$ihash" ]]; then
			reuse=1
		fi
		if ((reuse)); then
			printf '  %susing the verified cache: %s%s\n\n' "$DI" "$img" "$R"
		else
			printf '  %sdownloading %s from kali.download…%s\n' "$DI" "$ifile" "$R"
			if ! run_shown nt_nopc curl -fL -o "$part" "$surl/$ifile"; then
				rm -f -- "$part"
				term_close "download of $ifile failed" "$RE"
				return
			fi
			if ! kali_sha256 "$part" || [[ $KH != "$ihash" ]]; then
				printf '  %ssha256 mismatch — the download was deleted.%s\n' "$RE" "$R"
				printf '  %sexpected %s%s\n  %sgot      %s%s\n\n' "$DI" "$ihash" "$R" "$DI" "${KH:-none}" "$R"
				rm -f -- "$part"
				term_close "checksum mismatch — install stopped" "$RE"
				return
			fi
			mv -- "$part" "$img" || {
				term_close "cannot store $img" "$RE"
				return
			}
			printf '  %sverified (sha256 %s…)%s\n\n' "$GR" "${ihash:0:12}" "$R"
		fi
		win_path "$img"
		imgw=$WP
		kargs=(--install --from-file "$imgw" --name "$kn" --location "$wd")
		disp="wsl.exe --install --from-file $imgw --name $kn --location $wd"
	else
		kargs=(--install -d kali-linux --name "$kn" --location "$wd" --version 2)
		disp="wsl.exe --install -d kali-linux --name $kn --location $wd --version 2"
		if [[ $kw == y ]]; then
			kargs+=(--web-download)
			disp+=" --web-download"
		fi
	fi
	[[ $kl != y ]] && disp+=" --no-launch"
	printf '  %s$ %s%s\n\n' "$DI" "$disp" "$R"
	if ! confirm_yes "  Install $kn now? [y/N] "; then
		printf '  cancelled — nothing installed.\n'
		term_close "install cancelled"
		return
	fi
	printf '\n'
	if [[ $kl == y ]]; then
		# Launching runs Kali's interactive first-run user creation: the
		# whole terminal owns it (run_shown would hide the prompt in its
		# capture file — lib/tui.sh act_direct).
		run_tty nt_nopc wsl.exe "${kargs[@]}" && inst_ok=1
	else
		run_shown nt_nopc wsl.exe "${kargs[@]}" --no-launch && inst_ok=1
	fi
	if ((inst_ok)); then
		if [[ $km == ".wsl file" ]] && confirm_yes "  Delete the cached image $img now? [y/N] "; then
			rm -f -- "$img"
		fi
		if [[ $kl == y ]]; then
			term_close "$kn installed — its user was created in the launch" "$GR"
		else
			term_close "$kn installed — press Enter on it to create the Kali user" "$GR"
		fi
	else
		if [[ $km == ".wsl file" ]]; then
			printf '  %sif wsl.exe says a pre-release build is required: run wsl --update --pre-release yourself, then retry with I.%s\n\n' "$YE" "$R"
		fi
		term_close "install of $kn failed" "$RE"
	fi
}

do_kali_first_run() { # Enter on an uninitialized Kali (K7): Kali's own creation prompt
	need_wsl || return
	action_busy && return
	sel_distro || return
	need_fx_off || return
	local n=${D_NAME[$DX]} tf="" pf="" u="" puid="" last="" cand="" users=0
	term_open "First run — $n"
	printf '  %sKali creates its first user now, in its own prompt below.\n  The toolbox never sees or stores that password.%s\n\n' "$DI" "$R"
	run_tty wsl_tty -d "$n"
	# Re-probe (root batch) to learn the user Kali just created; offer to
	# make it the default. Still nothing here asks for a password.
	tf=$(mktemp "${TMPDIR:-/tmp}/wsl-kali.XXXXXX") || {
		term_close "left $n"
		start_scan
		return
	}
	nt_nopc wsl.exe -d "$n" -u root -e sh -c "$KALI_PROBE" >"$tf" 2>/dev/null
	parse_kali_probe "$tf" "${D_UID[$DX]}"
	# wsl.conf [user] default= can still say root while the new user only
	# lives in /etc/passwd: count those (uid >= 1000) so we can offer it.
	pf="${tf}.pass"
	nt_nopc wsl.exe -d "$n" -u root -e cat /etc/passwd >"$pf" 2>/dev/null
	while IFS=: read -r u _ puid _ _ _ _; do
		[[ $puid =~ ^[0-9]+$ ]] || continue
		((puid >= 1000 && puid < 65534)) || continue
		users=$((users + 1))
		last=$u
	done <"$pf"
	rm -f -- "$tf" "$pf"
	if [[ $PV_OSID != kali ]]; then
		# Not Kali after all (or the image was renamed): drop the Kali
		# verdict so Enter does not offer the first-run prompt again.
		D_KALI[$DX]=no
		start_scan
		return
	fi
	if [[ -n $PV_KUSER && $PV_KUSER != root ]]; then
		cand=$PV_KUSER
	elif ((users == 1)); then
		cand=$last
	fi
	if [[ -n $cand ]]; then
		printf '  %sdefault user in %s: %s%s\n\n' "$DI" "$n" "$cand" "$R"
		if confirm_yes "  Set $cand as the default user of $n? [y/N] "; then
			printf '\n'
			if run_shown nt_nopc wsl.exe --manage "$n" --set-default-user "$cand"; then
				term_close "$cand is the default user of $n" "$GR"
			else
				term_close "could not set the default user of $n" "$RE"
			fi
		else
			term_close "left $n — set $cand as default later with U" "$GR"
		fi
	elif ((users > 1)); then
		printf '  %sseveral users exist in %s — set one with U (press Enter again to finish first-run setup).%s\n\n' "$YE" "$n" "$R"
		term_close "left $n"
	else
		kali_add_user "$n"
	fi
	start_scan
}

kali_add_user() { # distro : no user yet (an imported rootfs starts as root, K13) -> adduser, sudo, default
	local n=$1 u=""
	printf '  %sNo user exists in %s yet (an imported rootfs has no first-run prompt).%s\n\n' "$YE" "$n" "$R"
	ask u "  New user name (empty = later): " ""
	[[ -n $u ]] || {
		term_close "left $n — press Enter on it again to create its user"
		return
	}
	[[ $u =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || {
		term_close "$u is not a valid user name (lower case, digits, _ -)" "$RE"
		return
	}
	confirm_yes "  Create $u in $n (adduser asks for its password), add it to sudo and make it the default? [y/N] " || {
		term_close "left $n"
		return
	}
	cmd_label wsl.exe -d "$n" -u root -e adduser "$u"
	run_tty wsl_tty -d "$n" -u root -e adduser "$u" || {
		term_close "could not create $u in $n" "$RE"
		return
	}
	printf '\n'
	run_shown nt_nopc wsl.exe -d "$n" -u root -e usermod -aG sudo "$u" || {
		term_close "$u exists but could not join sudo in $n" "$YE"
		return
	}
	if run_shown nt_nopc wsl.exe --manage "$n" --set-default-user "$u"; then
		term_close "$u created, in sudo, and the default user of $n" "$GR"
	else
		term_close "$u created; could not make it the default — use U" "$YE"
	fi
}

do_kali_set_user() { # U on the KALI sheet : wsl --manage --set-default-user (K7)
	need_wsl || return
	action_busy && return
	((SHEET == 3)) || {
		not_here U "default user works on the KALI sheet"
		return
	}
	sel_distro || return
	need_fx_off || return
	local n=${D_NAME[$DX]} tf="" u="" cur="" uname="" uuid="" rest="" i def=""
	local -a ulist=()
	term_open "Default user — $n"
	cur=${D_KUSER[$DX]:-root}
	printf '  %scurrent default in the Kali config: %s%s\n\n' "$DI" "$cur" "$R"
	if ! ((D_RUN[DX])); then
		printf '  %s%s is stopped: listing its users starts it (WSL stops an idle distro again).%s\n' "$DI" "$n" "$R"
		if ! confirm_yes "  Start $n to list its users? [y/N] "; then
			term_close "cancelled"
			return
		fi
		printf '\n'
	fi
	tf=$(mktemp "${TMPDIR:-/tmp}/wsl-kali.XXXXXX") || {
		term_close "cannot probe $n" "$RE"
		return
	}
	nt_nopc wsl.exe -d "$n" -u root -e cat /etc/passwd >"$tf" 2>/dev/null
	while IFS=: read -r uname rest uuid rest || [[ -n $uname ]]; do
		[[ $uuid =~ ^[0-9]+$ ]] || continue
		((uuid >= 1000 && uuid < 65534)) || continue
		ulist+=("$uname:$uuid")
	done <"$tf"
	rm -f -- "$tf"
	if ((${#ulist[@]} == 0)); then
		printf '  %sno unprivileged user in %s yet — press Enter on it to run first-time setup first.%s\n' "$YE" "$n" "$R"
		term_close "no user to set" "$YE"
		return
	fi
	printf '  users in %s:\n' "$n"
	for ((i = 0; i < ${#ulist[@]}; i++)); do
		printf '    %s (uid %s)\n' "${ulist[i]%%:*}" "${ulist[i]#*:}"
	done
	printf '\n'
	[[ $cur == root ]] || def=$cur
	ask u "  Default user name: " "$def"
	for ((i = 0; i < ${#ulist[@]}; i++)); do
		[[ ${ulist[i]%%:*} == "$u" ]] && break
	done
	if ((i >= ${#ulist[@]})); then
		printf '  %s%s is not a user in %s — nothing changed.%s\n' "$YE" "$u" "$n" "$R"
		term_close "cancelled" "$YE"
		return
	fi
	if [[ $u == "$cur" ]]; then
		term_close "$u already is the default user of $n" "$MU"
		return
	fi
	if ! confirm_yes "  Set $u as the default user of $n? [y/N] "; then
		term_close "cancelled"
		return
	fi
	printf '\n'
	if run_shown nt_nopc wsl.exe --manage "$n" --set-default-user "$u"; then
		term_close "$u is the default user of $n" "$GR"
	else
		term_close "could not set the default user of $n" "$RE"
	fi
}

kali_refresh_probe() { # i : re-read the probe through a clean root shell; 0 ok, 1 not Kali, 2 unreadable
	local i=$1 n=${D_NAME[$1]} f
	f=$(mktemp) || return 2
	nt_nopc wsl.exe -d "$n" -u root -e sh -c "$KALI_PROBE" >"$f" 2>/dev/null
	[[ -s $f ]] || {
		rm -f "$f"
		return 2
	}
	kali_vcx
	parse_kali_probe "$f" "${D_UID[$i]}"
	rm -f "$f"
	[[ ${PV_OSID:-} == kali ]] || return 1
	D_KALI[$i]=yes
	D_KOSVER[$i]=${PV_OSVER:-}
	D_KUSER[$i]=${PV_KUSER:-}
	D_KEX[$i]=${PV_KEX:-no}
	D_KEXV[$i]=${PV_KEXV:-}
	D_KSWIN[$i]=${PV_KSWIN:-0}
	D_KSSL[$i]=${PV_KSSL:-0}
	D_KSESM[$i]=${PV_KSESM:-0}
	return 0
}

kali_ensure_running() { # i : start the distro if it is stopped; 0 running, 1 declined or failed
	local i=$1 n=${D_NAME[$1]}
	((D_RUN[i])) && return 0
	printf '  %s%s is stopped — it must be running for this.%s\n' "$YE" "$n" "$R"
	confirm_yes "  Start $n now? [y/N] " || {
		term_close "start $n cancelled" "$MU"
		return 1
	}
	printf '\n'
	if run_shown nt_nopc wsl.exe -d "$n" -e true; then
		if [[ -n $GATE ]]; then # still stopped: the steps after it need it running
			term_close
			return 1
		fi
		D_RUN[$i]=1
		return 0
	fi
	term_close "could not start $n" "$RE"
	return 1
}

do_kali_kex() { # w on the KALI sheet : open the Win-KeX GUI, or install it first
	need_wsl || return
	action_busy && return
	((SHEET == 3)) || {
		not_here w "Win-KeX is for the KALI sheet"
		return
	}
	sel_distro || return
	need_fx_off || return
	local i=$DX n=${D_NAME[$DX]}
	term_open "Win-KeX — $n"
	kali_ensure_running "$i" || return
	kali_refresh_probe "$i"
	case $? in
	1)
		D_KALI[$i]=no
		term_close "$n is not a Kali distro — nothing changed" "$RE"
		;;
	2) term_close "could not read $n — press r and try again" "$RE" ;;
	0) if [[ ${D_KEX[$i]} == yes ]]; then kali_kex_open "$i"; else kali_kex_install "$i"; fi ;;
	esac
}

kali_modes() { # -> KM_DEF KM_HINT KM_OPT, the modes this CPU can run (ARM64: enhanced only)
	KM_DEF=win KM_OPT="win|sl|esm"
	KM_HINT="window (--win) | seamless (--sl) | enhanced (--esm)"
	[[ $KH_ARCH == arm64 ]] && KM_DEF=esm KM_OPT=esm KM_HINT="ARM64 runs enhanced (--esm) only"
	return 0
}

kali_kex_open() { # distro index : pick a mode, then open the desktop (action screen is up)
	local i=$1 n=${D_NAME[$1]} kgm kgs kgr
	kali_modes
	form_new
	form_add kgm "mode" pick "$KM_DEF" "$KM_HINT" "$KM_OPT"
	form_add kgs "sound" yn y
	form_add kgr "run as root" yn n "root needs a second confirmation"
	form_note "Opens in its own window, which keeps the session alive: leave it open. The first start asks there for a new Win-KeX password; the toolbox never sees it."
	form_run "Open Win-KeX" "" "" || {
		term_close "Win-KeX not opened"
		return
	}
	kali_kex_start "$i" "$kgm" "$kgs" "$kgr"
}

kali_root_ok() { # distro name : the second confirmation for a root session
	confirm_yes "  Run Win-KeX as root in $1? [y/N] " && return 0
	term_close "Win-KeX cancelled"
	return 1
}

kali_kex_start() { # distro index, mode, sound y|n, root y|n : start server and client
	local i=$1 n=${D_NAME[$1]} mode=$2 u=${D_KUSER[$1]:-root}
	local -a ka=("--$mode")
	if [[ $4 == y || $u == root ]]; then
		kali_root_ok "$n" || return
		u=root
	fi
	# Starting enhanced mode through --wtstart restarts xrdp.
	if [[ $mode == esm && $u != root ]] && ((D_KSESM[i])); then
		confirm_yes "  Enhanced mode is already running and restarts: its open desktop ends (S reconnects instead). Restart it? [y/N] " || {
			term_close "Win-KeX left as it was"
			return
		}
	fi
	[[ $3 == y ]] && ka+=(-s)
	[[ $mode == esm && $KH_ARCH == arm64 ]] && ka+=(--ip)
	# --wtstart holds the window, but its client only knows the first user's
	# display and password file, so root gets a plain start.
	[[ $u == root ]] || ka+=(--wtstart)
	kali_kex_window "$n" "$u" "$mode" "${ka[@]}"
}

# A window of its own: kex can ask for passwords there, and the wsl.exe that
# stays open in it keeps the distro and the desktop alive.
kali_kex_window() { # distro user mode kex-args...
	local n=$1 u=$2 mode=$3
	local -a run
	shift 3
	ok_distro_name "$n" || {
		term_close "$n: this name cannot be passed to a new window" "$RE"
		return
	}
	run=(kex "$@")
	[[ " $* " == *" --wtstart "* ]] ||
		run=(sh -c "kex $*; echo; echo Keep this window open while you use Win-KeX. Enter closes it.; read _")
	if run_shown nt_nopc cmd.exe /c start "Win-KeX $mode ($n)" wsl.exe -d "$n" -u "$u" -e "${run[@]}"; then
		term_close "Win-KeX is opening in its own window — keep that window open" "$GR"
	else
		term_close "could not open a window for Win-KeX" "$RE"
	fi
}

kali_kex_install() { # distro index : apt install kali-win-kex (action screen is up, probe fresh)
	local i=$1 n=${D_NAME[$1]} u=${D_KUSER[$1]:-root} fr
	local -a pre=(wsl_tty -d "$n" -u "$u" -e)
	[[ $u == root ]] || pre+=(sudo)
	if [[ ${D_FREE[$i]} =~ ^[0-9]+$ && ${D_TOT[$i]} =~ ^[0-9]+$ ]] && ((D_TOT[i] > 0 && D_FREE[i] * 10 < D_TOT[i])); then
		kb_human "${D_FREE[$i]}"
		fr=$KBH
		kb_human "${D_TOT[$i]}"
		printf '  %sOnly %s of %s free on the drive that holds %s — an install may fill it.%s\n' "$YE" "$fr" "$KBH" "$n" "$R"
	fi
	confirm_yes "  Install Win-KeX (kali-win-kex and its desktop) in $n? [y/N] " || {
		term_close "nothing installed" "$MU"
		return
	}
	if ! run_tty "${pre[@]}" apt update; then
		term_close "apt update failed in $n" "$RE"
		return
	fi
	if ! run_tty "${pre[@]}" apt install -y kali-win-kex; then
		term_close "kali-win-kex install failed in $n" "$RE"
		return
	fi
	if confirm_yes "  Install kali-linux-large too (several GB, needed by some images)? [y/N] " &&
		! run_tty "${pre[@]}" apt install -y kali-linux-large; then
		term_close "kali-win-kex installed, kali-linux-large failed in $n" "$YE"
		return
	fi
	term_close "Win-KeX installed in $n — press w again to open it" "$GR"
}

do_kali_kex_uninstall() {
	need_wsl || return
	action_busy && return
	((SHEET == 3)) || {
		not_here W "uninstall Win-KeX is for the KALI sheet"
		return
	}
	sel_distro || return
	need_fx_off || return
	local i=$DX n=${D_NAME[$DX]} u
	local -a pre
	term_open "Remove Win-KeX — $n"
	kali_ensure_running "$i" || return
	kali_refresh_probe "$i"
	case $? in
	1)
		D_KALI[$i]=no
		term_close "$n is not a Kali distro — nothing removed" "$RE"
		return
		;;
	2)
		term_close "could not read $n — press r and try again" "$RE"
		return
		;;
	0)
		;;
	esac
	[[ ${D_KEX[$i]} == yes ]] || {
		term_close "Win-KeX is not installed in $n" "$MU"
		return
	}
	u=${D_KUSER[$i]:-}
	[[ -n $u ]] || u=root
	if ! confirm_yes "  Remove kali-win-kex from $n? [y/N] "; then
		term_close "cancelled — nothing removed" "$MU"
		return
	fi
	if [[ ${D_KSWIN[$i]:-0} == 1 ]]; then
		printf '\n'
		run_shown nt_nopc wsl.exe -d "$n" -u "$u" -e kex --win --stop
	fi
	if [[ ${D_KSSL[$i]:-0} == 1 ]]; then
		run_shown nt_nopc wsl.exe -d "$n" -u "$u" -e kex --sl --stop
	fi
	if [[ ${D_KSESM[$i]:-0} == 1 ]]; then
		run_shown nt_nopc wsl.exe -d "$n" -u "$u" -e kex --esm --stop
	fi
	pre=(wsl_tty -d "$n" -u "$u" -e)
	[[ $u == root ]] || pre+=(sudo)
	if ! run_tty "${pre[@]}" apt remove -y kali-win-kex; then
		term_close "apt remove failed in $n — the package may still be installed" "$RE"
		return
	fi
	if confirm_yes "  Also purge the configuration? [y/N] "; then
		if run_tty "${pre[@]}" apt purge -y kali-win-kex; then
			term_close "kali-win-kex purged in $n" "$GR"
		else
			term_close "kali-win-kex is removed; the purge failed in $n" "$YE"
		fi
	else
		term_close "kali-win-kex removed in $n" "$GR"
	fi
}

do_unregister() { # d : the name typed
	need_wsl || return
	action_busy && return
	((SHEET == 0 || SHEET == 3)) || {
		not_here d "unregister works on the DISTROS or KALI sheet"
		return
	}
	sel_distro || return
	need_fx_off || return
	local n=${D_NAME[$DX]} a kali=${D_KALI[$DX]:-no} base=${D_BASE[$DX]}
	term_open "Unregister — $n"
	[[ -n ${D_OWNER[$DX]} ]] && printf '  %s%s is managed by %s: remove it there instead, or that app breaks.%s\n\n' "$YE" "$n" "${D_OWNER[$DX]}" "$R"
	printf '  %sThis deletes %s and its disk for good:%s\n' "$RE" "$n" "$R"
	printf '    %s\n' "${D_VHD[$DX]:-${D_BASE[$DX]:-its files}}"
	if [[ ${D_KALI[$DX]:-no} == yes ]]; then
		printf '  %sWin-KeX sessions inside it die with the distro.%s\n' "$DI" "$R"
		printf '  %sStore installs: the Start-menu launcher may remain until removed in Windows Settings.%s\n' "$DI" "$R"
	fi
	printf '  %sEvery file inside it is gone. E exports a .tar first if you may want it back.%s\n\n' "$DI" "$R"
	if [[ ${D_KALI[$DX]:-no} == yes ]]; then
		if confirm_yes "  Export $n to a .tar first? [y/N] "; then
			term_close "export $n with E first, then unregister with d"
			return
		fi
		printf '\n'
	fi
	ask a "  Type the name ($n) to unregister: "
	if [[ $a != "$n" ]]; then
		printf '  cancelled — nothing removed.\n'
		term_close "unregister cancelled"
		return
	fi
	printf '\n'
	if ! run_shown nt_nopc wsl.exe --unregister "$n"; then
		term_close "could not unregister $n" "$RE"
		return
	fi
	if [[ $kali != no ]]; then kali_after_unregister "$n" "$base"; else term_close "$n unregistered" "$GR"; fi
}

kali_after_unregister() { # distro base : K11 step 3 — report leftovers, offer the image cache and WT profiles
	local n=$1 base=$2 msg="$1 unregistered" f k
	local -a items=() imgs=()
	printf '\n'
	if [[ -n $base && -d $base ]]; then
		for f in "$base"/* "$base"/.[!.]* "$base"/..?*; do
			[[ -e $f || -L $f ]] && items+=("$f")
		done
		if ((${#items[@]})); then
			printf '  %sIts folder is still there with %d item(s); nothing in it was deleted:%s\n    %s\n' "$YE" "${#items[@]}" "$R" "$base"
			for ((k = 0; k < ${#items[@]} && k < 5; k++)); do printf '      %s\n' "${items[k]##*/}"; done
			msg+=", its folder still holds files"
		else
			printf '  %sIts folder is left empty: %s%s\n' "$DI" "$base" "$R"
		fi
	else
		printf '  %sIts folder is gone.%s\n' "$DI" "$R"
	fi
	kali_cache_dir
	for f in "$KCD"/*.wsl "$KCD"/*.wsl.part; do
		[[ -f $f ]] && imgs+=("$f")
	done
	if ((${#imgs[@]})); then
		printf '\n  %s%d downloaded Kali image(s) in %s%s\n' "$TX" "${#imgs[@]}" "$KCD" "$R"
		if confirm_yes "  Delete them (a new install downloads again)? [y/N] " && gate "delete ${#imgs[@]} image(s) in $KCD"; then
			if rm -f -- "${imgs[@]}" "$KCD/SHA256SUMS"; then msg+=", cached images deleted"; else msg+=", could not delete the cached images"; fi
		fi
	fi
	if wt_settings_path; then
		wt_ours "$WT_SP" "$n"
		if ((${#WT_FOUND[@]})); then
			printf '\n  %s%d Windows Terminal Win-KeX profile(s) open %s.%s\n' "$TX" "${#WT_FOUND[@]}" "$n" "$R"
			if confirm_yes "  Remove them (settings.json is backed up first)? [y/N] "; then
				if wt_drop_ours && wt_commit "$WT_SP"; then msg+=", its WT profiles removed"; else msg+=", WT profiles kept ($WT_ERR)"; fi
			fi
		fi
	fi
	term_close "$msg" "$GR"
}

# --- K12: Windows Terminal Win-KeX profiles (optional, confirm-gated) ------
# One profile per kex mode, written to Windows Terminal's settings.json by a
# line-based edit (no jq/python, invariant 7): everything outside the edited
# object stays byte-identical. Kali's documented examples
# (kali.org/docs/wsl/win-kex, "Optional Steps") reuse one GUID for the window
# and seamless profiles, so this tool owns its own GUID per mode. WT_GUID_OLD
# is the single GUID the first K12 cut wrote; P removes it too.
WT_GUID_OLD="{4d9e7f2a-8b3c-4d5e-9f6a-1b2c3d4e5f6a}"

wt_guid() { # mode -> WG
	case $1 in
	win) WG="{a3d5f0c2-6e41-4b8a-9c27-5f1e8d0b7a01}" ;;
	sl) WG="{a3d5f0c2-6e41-4b8a-9c27-5f1e8d0b7a02}" ;;
	esm) WG="{a3d5f0c2-6e41-4b8a-9c27-5f1e8d0b7a03}" ;;
	*) WG=$WT_GUID_OLD ;;
	esac
}

wt_settings_path() { # -> WT_SP, the first Windows Terminal settings.json found
	WT_SP=""
	on_windows || return 1
	# learn.microsoft.com/windows/terminal/install "Settings JSON file":
	# stable, preview, then unpackaged (Scoop, Chocolatey, ...)
	local base="${LOCALAPPDATA:-${USERPROFILE:-}/AppData/Local}" c
	for c in "$base/Packages/Microsoft.WindowsTerminal_8wekyb3d8bbwe/LocalState/settings.json" \
		"$base/Packages/Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe/LocalState/settings.json" \
		"$base/Microsoft/Windows Terminal/settings.json"; do
		w2u "$c"
		[[ -f $WU ]] && {
			WT_SP=$WU
			return 0
		}
	done
	return 1
}

wt_backup() { # file -> WT_BAK, a timestamped copy beside the original
	WT_BAK=""
	local f=$1 bk
	bk="${f%/*}/settings.json.bak-$(date +%Y%m%d-%H%M%S)"
	[[ -e $bk ]] && bk="$bk-$$"
	cp -- "$f" "$bk" 2>/dev/null || return 1
	WT_BAK=$bk
}

wt_read() { # file -> WL (lines, CRs kept), WT_NL (1 = ends with a newline)
	local l=""
	WL=() WT_NL=1
	while IFS= read -r l; do WL+=("$l"); done <"$1" || :
	[[ -n $l ]] && WL+=("$l") && WT_NL=0
	return 0
}

wt_write() { # file : WL back into it, in place (a symlinked settings.json stays a link)
	local f=$1 t="$1.tmp-$$" n=${#WL[@]}
	if ((WT_NL)); then
		printf '%s\n' "${WL[@]}" >"$t" 2>/dev/null
	else
		{
			((n > 1)) && printf '%s\n' "${WL[@]:0:n-1}"
			printf '%s' "${WL[n - 1]}"
		} >"$t" 2>/dev/null
	fi || {
		rm -f -- "$t"
		return 1
	}
	cat -- "$t" >"$f" 2>/dev/null || {
		rm -f -- "$t"
		return 1
	}
	rm -f -- "$t"
}

wt_strip() { # json line -> WS, its { } [ ] outside strings and // comments
	local s=${1//\\\\/} o="" q=0 seg
	s=${s//\\\"/}
	while :; do
		seg=${s%%\"*}
		if ((q == 0)); then
			if [[ $seg == *//* ]]; then
				o+=${seg%%//*}
				break
			fi
			o+=$seg
		fi
		[[ $s == *\"* ]] || break
		s=${s#*\"}
		q=$((1 - q))
	done
	WS=${o//[^\[\]\{\}]/}
}

wt_trim() { # line -> WT_T without its CR and outer blanks
	WT_T=${1%$'\r'}
	WT_T=${WT_T#"${WT_T%%[![:space:]]*}"}
	WT_T=${WT_T%"${WT_T##*[![:space:]]}"}
}

wt_scan() { # WL -> WT_LO / WT_LE (lines of the profiles list's [ and ]), WT_OS / WT_OE (its objects)
	local i n=${#WL[@]} k c d=0 seen=0
	WT_LO=-1 WT_LE=-1 WT_OS=() WT_OE=() WT_ERR=""
	for ((i = 0; i < n; i++)); do
		case ${WL[i]} in *'"list"'*:*) break ;; esac
	done
	((i < n)) || {
		WT_ERR="settings.json has no profiles list"
		return 1
	}
	for (( ; i < n; i++)); do
		wt_strip "${WL[i]}"
		for ((k = 0; k < ${#WS}; k++)); do
			c=${WS:k:1}
			if ((! seen)); then
				[[ $c == '[' ]] && seen=1 d=1 WT_LO=$i
				continue
			fi
			case $c in
			'{' | '[')
				[[ $c == '{' ]] && ((d == 1)) && WT_OS+=("$i")
				d=$((d + 1))
				;;
			*)
				d=$((d - 1))
				[[ $c == '}' ]] && ((d == 1)) && WT_OE+=("$i")
				((d == 0)) && {
					WT_LE=$i
					return 0
				}
				;;
			esac
		done
	done
	WT_ERR="the profiles list in settings.json never closes"
	return 1
}

wt_find() { # guid -> WT_O, the index of the list object holding it (-1 = none); 1 when it is not one block of lines
	local o g=-1 i
	WT_O=-1
	for ((i = WT_LO; i <= WT_LE; i++)); do
		[[ ${WL[i]} == *"$1"* ]] && {
			g=$i
			break
		}
	done
	((g >= 0)) || return 0
	for ((o = 0; o < ${#WT_OS[@]}; o++)); do
		((WT_OS[o] <= g && g <= WT_OE[o])) && WT_O=$o
	done
	((WT_O >= 0)) || {
		WT_ERR="the profile $1 sits outside the profiles list"
		return 1
	}
	wt_trim "${WL[WT_OS[WT_O]]}"
	[[ $WT_T == '{' ]] || {
		WT_ERR="the profile $1 does not start on its own line"
		return 1
	}
	wt_trim "${WL[WT_OE[WT_O]]}"
	[[ $WT_T == '}' || $WT_T == '},' ]] || {
		WT_ERR="the profile $1 does not end on its own line"
		return 1
	}
	((WT_OS[WT_O] > WT_LO && WT_OE[WT_O] < WT_LE)) || {
		WT_ERR="the profile $1 shares a line with the list"
		return 1
	}
}

wt_jesc() { # text -> JE, escaped for a JSON string
	JE=${1//\\/\\\\}
	JE=${JE//\"/\\\"}
}

wt_profile_lines() { # mode distro user arch -> WP (the object's lines, no EOL, closing "}" last)
	local mode=$1 n=$2 u=$3 arch=$4 ind in2 cmd lbl ic
	ind="    " in2="        "
	if ((${#WT_OS[@]})); then
		ind=${WL[WT_OS[0]]%%[![:space:]]*}
		in2=${WL[WT_OS[0] + 1]%%[![:space:]]*}
		((${#in2} > ${#ind})) || in2="$ind    "
	else
		ind="${WL[WT_LO]%%[![:space:]]*}    "
		in2="$ind    "
	fi
	cmd="wsl.exe -d $n kex"
	case $mode in
	sl) cmd+=" --sl" lbl=seamless ;;
	esm) cmd+=" --esm" lbl=enhanced ;;
	*) lbl=window ;;
	esac
	cmd+=" --wtstart -s"
	[[ $mode == esm && $arch == arm64 ]] && cmd+=" --ip"
	WT_CMD=$cmd
	wt_guid "$mode"
	wt_jesc "Win-KeX $lbl ($n)"
	WP=("$ind{" "$in2\"guid\": \"$WG\"," "$in2\"hidden\": false," "$in2\"name\": \"$JE\",")
	wt_jesc "$cmd"
	WP+=("$in2\"commandline\": \"$JE\"")
	ic="${USERPROFILE:-}\\Pictures\\icons\\kali-menu.png"
	w2u "$ic"
	if [[ -n ${USERPROFILE:-} && -f $WU ]]; then
		wt_jesc "$ic"
		WP[${#WP[@]} - 1]+=","
		WP+=("$in2\"icon\": \"$JE\"")
	fi
	if [[ -n $u && $u != root ]]; then
		wt_jesc "\\\\wsl\$\\$n\\home\\$u"
		WP[${#WP[@]} - 1]+=","
		WP+=("$in2\"startingDirectory\": \"$JE\"")
	fi
	WP+=("$ind}")
}

wt_comma() { # line -> WT_C, the same line with a comma after its last "}"
	local cr=""
	[[ $1 == *$'\r' ]] && cr=$'\r'
	WT_C=${1%$'\r'}
	WT_C="${WT_C%\}*}},${WT_C##*\}}$cr"
}

wt_put() { # mode distro user arch : add or replace that mode's profile in WL
	local eol="" i k o pre rest last
	local -a out=()
	[[ ${WL[0]:-} == *$'\r' ]] && eol=$'\r'
	wt_scan || return 1
	wt_guid "$1"
	wt_find "$WG" || return 1
	wt_profile_lines "$@"
	o=$WT_O
	if ((o >= 0)); then # replace in place, keeping its trailing comma
		wt_trim "${WL[WT_OE[o]]}"
		[[ $WT_T == '},' ]] && WP[${#WP[@]} - 1]+=","
		for ((i = 0; i < WT_OS[o]; i++)); do out+=("${WL[i]}"); done
		for ((k = 0; k < ${#WP[@]}; k++)); do out+=("${WP[k]}$eol"); done
		for ((i = WT_OE[o] + 1; i < ${#WL[@]}; i++)); do out+=("${WL[i]}"); done
	elif ((WT_LE == WT_LO)); then # "list": [] on one line
		rest=${WL[WT_LO]#*\[}
		pre=${WL[WT_LO]%"$rest"}
		wt_trim "$rest"
		[[ $WT_T == ']'* ]] || {
			WT_ERR="the profiles list is on one line — add the profile in Windows Terminal"
			return 1
		}
		for ((i = 0; i < WT_LO; i++)); do out+=("${WL[i]}"); done
		out+=("$pre$eol")
		for ((k = 0; k < ${#WP[@]}; k++)); do out+=("${WP[k]}$eol"); done
		out+=("${WL[WT_LO]%%[![:space:]]*}$WT_T$eol")
		for ((i = WT_LO + 1; i < ${#WL[@]}; i++)); do out+=("${WL[i]}"); done
	else # append as the last profile
		wt_trim "${WL[WT_LE]}"
		[[ $WT_T == ']'* ]] || {
			WT_ERR="the profiles list does not end on its own line"
			return 1
		}
		last=-1
		((${#WT_OE[@]})) && last=${WT_OE[${#WT_OE[@]} - 1]}
		WT_C=""
		if ((last >= 0)); then
			wt_trim "${WL[last]}"
			case $WT_T in
			'}') wt_comma "${WL[last]}" ;;
			'},') ;;
			*)
				WT_ERR="the last profile does not end on its own line — add the profile in Windows Terminal"
				return 1
				;;
			esac
		fi
		for ((i = 0; i < WT_LE; i++)); do
			if ((i == last)) && [[ -n $WT_C ]]; then out+=("$WT_C"); else out+=("${WL[i]}"); fi
		done
		for ((k = 0; k < ${#WP[@]}; k++)); do out+=("${WP[k]}$eol"); done
		for ((i = WT_LE; i < ${#WL[@]}; i++)); do out+=("${WL[i]}"); done
	fi
	WL=("${out[@]}")
	wt_check "$WG" 1
}

wt_drop() { # guid : remove that profile from WL (no-op when absent)
	local i o p t
	local -a out=()
	wt_scan || return 1
	wt_find "$1" || return 1
	o=$WT_O
	((o >= 0)) || return 0
	wt_trim "${WL[WT_OE[o]]}"
	t=$WT_T
	p=-1
	# the last profile goes: its predecessor must lose a trailing comma
	if [[ $t == '}' ]] && ((o > 0)); then
		p=${WT_OE[o - 1]}
		wt_trim "${WL[p]}"
		[[ $WT_T == *'},' ]] || p=-1
	fi
	for ((i = 0; i < ${#WL[@]}; i++)); do
		((i >= WT_OS[o] && i <= WT_OE[o])) && continue
		if ((i == p)); then
			t=${WL[i]%$'\r'}
			t=${t%"${t##*[![:space:]]}"}
			t=${t%,}
			[[ ${WL[i]} == *$'\r' ]] && t+=$'\r'
			out+=("$t")
		else
			out+=("${WL[i]}")
		fi
	done
	WL=("${out[@]}")
	wt_check "$1" 0
}

wt_check() { # guid count : WL still parses as a list and holds that guid that many times
	local i c=0
	wt_scan || return 1
	for ((i = WT_LO; i <= WT_LE; i++)); do
		[[ ${WL[i]} == *"$1"* ]] && c=$((c + 1))
	done
	((c == $2)) || {
		WT_ERR="the edit did not come out as expected — nothing written"
		return 1
	}
}

wt_commit() { # file : back the file up, then write WL into it; WT_ERR on failure
	gate "write $1" || {
		WT_ERR="nothing was written"
		return 1
	}
	wt_backup "$1" || {
		WT_ERR="could not back up $1 — nothing written"
		return 1
	}
	wt_write "$1" || {
		act_log 1 "write $1"
		WT_ERR="could not write $1 — the backup is ${WT_BAK##*/}"
		return 1
	}
	act_log 0 "write $1"
}

wt_save() { # file what : wt_commit, then close the action screen with the result
	wt_commit "$1" || {
		term_close "$WT_ERR" "$RE"
		return 1
	}
	term_close "$2 (backup: ${WT_BAK##*/})" "$GR"
}

wt_ours() { # file [distro] -> WL, WT_FOUND (this tool's profile GUIDs; with a distro, only those launching it)
	local m i k hit
	WT_FOUND=()
	wt_read "$1"
	for m in win sl esm old; do
		wt_guid "$m"
		hit=0
		for ((i = 0; i < ${#WL[@]}; i++)); do
			[[ ${WL[i]} == *"$WG"* ]] && {
				hit=1
				break
			}
		done
		((hit)) || continue
		if [[ -n ${2:-} ]]; then
			wt_scan && wt_find "$WG" && ((WT_O >= 0)) || continue
			hit=0
			for ((k = WT_OS[WT_O]; k <= WT_OE[WT_O]; k++)); do
				case ${WL[k]} in *"wsl.exe -d $2 "* | *"wsl.exe -d $2\""*) hit=1 ;; esac
			done
			((hit)) || continue
		fi
		WT_FOUND+=("$WG")
	done
	return 0
}

wt_drop_ours() { # WT_FOUND out of WL; WT_ERR on failure
	local g
	for g in "${WT_FOUND[@]}"; do wt_drop "$g" || return 1; done
}

wt_guard() { # key : the shared checks of p and P -> DX, WT_SP
	need_wsl || return 1
	action_busy && return 1
	((SHEET == 3)) || {
		not_here "$1" "Windows Terminal profiles are for the KALI sheet"
		return 1
	}
	sel_distro || return 1
	need_fx_off || return 1
	[[ ${D_KALI[$DX]:-no} != no ]] || {
		not_here "$1" "${D_NAME[$DX]} is not Kali"
		return 1
	}
	wt_settings_path || {
		toast "Windows Terminal settings.json not found — nothing to add the profile to" "$MU"
		return 1
	}
}

do_kali_wt_profile() { # p on the KALI sheet : add/update a Win-KeX profile in Windows Terminal
	wt_guard p || return
	local i=$DX n=${D_NAME[$DX]} def=win mode
	[[ $KH_ARCH == arm64 ]] && def=esm
	term_open "Windows Terminal profile — $n"
	form_new
	form_add wpm "mode" pick "$def" "window (--win) | seamless (--sl) | enhanced (--esm; the ARM64 default)" "win|sl|esm"
	form_note "Adds or updates one \"Win-KeX <mode> ($n)\" profile in $WT_SP. It runs wsl.exe -d $n kex [--sl|--esm] --wtstart -s. The file is backed up beside itself first; P removes the profiles again."
	form_run "Save profile" "" "" || {
		term_close "profile unchanged"
		return
	}
	mode=$wpm
	wt_read "$WT_SP"
	if ! wt_put "$mode" "$n" "${D_KUSER[$i]:-}" "$KH_ARCH"; then
		term_close "$WT_ERR" "$RE"
		return 1
	fi
	wt_save "$WT_SP" "Windows Terminal profile saved: $WT_CMD"
}

do_kali_wt_remove() { # P on the KALI sheet : remove this tool's Win-KeX profiles from Windows Terminal
	wt_guard P || return
	wt_ours "$WT_SP"
	((${#WT_FOUND[@]})) || {
		toast "no Win-KeX profile from this tool in Windows Terminal" "$MU"
		return
	}
	term_open "Windows Terminal profile — remove"
	printf '  %s%d Win-KeX profile(s) from this tool in%s %s\n\n' "$TX" "${#WT_FOUND[@]}" "$R" "$WT_SP"
	confirm_yes "  Remove them (settings.json is backed up first)? [y/N] " || {
		term_close "profiles kept"
		return
	}
	wt_drop_ours || {
		term_close "$WT_ERR" "$RE"
		return 1
	}
	wt_save "$WT_SP" "removed ${#WT_FOUND[@]} Win-KeX profile(s) from Windows Terminal"
}

do_compact() { # c : diskpart compact vdisk, after wsl --shutdown
	need_wsl || return
	action_busy && return
	((SHEET <= 1 || SHEET == 3)) || {
		not_here c "compact works on distros, disks and kali"
		return
	}
	sel_distro || return
	need_fx_off || return
	local n=${D_NAME[$DX]} v=${D_VHD[$DX]} sf before=${D_KB[$DX]}
	[[ -n $v ]] || {
		toast "$n is WSL 1 — no .vhdx to compact" "$YE"
		return
	}
	nt_is_admin || {
		toast "compact needs an elevated Git Bash (Run as administrator)" "$YE"
		return
	}
	term_open "Compact — ${v##*/} of $n"
	printf '  WSL is shut down first (every distro stops). Running now:\n\n'
	say_running
	printf '  %sdiskpart attaches the disk read-only and compacts it; this takes a while.%s\n\n' "$DI" "$R"
	if ! confirm_yes "  Shut WSL down and compact? [y/N] "; then
		printf '  cancelled — nothing changed.\n'
		term_close "compact cancelled"
		return
	fi
	printf '\n'
	run_shown nt_nopc wsl.exe --shutdown || {
		term_close "wsl --shutdown failed — not compacted" "$RE"
		return
	}
	sf=$(mktemp "${TMPDIR:-/tmp}/wsl-compact.XXXXXX") || {
		term_close "cannot write the diskpart script" "$RE"
		return
	}
	win_path "$v"
	printf 'select vdisk file="%s"\r\nattach vdisk readonly\r\ncompact vdisk\r\ndetach vdisk\r\n' "$WP" >"$sf"
	win_path "$sf"
	if run_shown nt_nopc diskpart /s "$WP"; then
		rm -f -- "$sf"
		local kb
		read -r _ _ _ _ kb _ < <(ls -ln -- "$v" 2>/dev/null)
		if [[ -n $before && -n $kb && $kb != *[!0-9]* ]]; then
			kb=$((kb / 1024))
			kb_human "$before"
			printf '  %s → ' "$KBH"
			kb_human "$kb"
			printf '%s\n' "$KBH"
		fi
		term_close "${v##*/} of $n compacted" "$GR"
	else
		rm -f -- "$sf"
		term_close "compact failed — see the output" "$RE"
	fi
}

do_open_folder() { # Enter on disks
	need_wsl || return
	sel_distro || return
	local d=${D_BASE[$DX]}
	[[ -n $d ]] || {
		toast "no folder known for ${D_NAME[$DX]}" "$YE"
		return
	}
	need_fx_off || return
	win_path "$d"
	nt_nopc explorer.exe "$WP" >/dev/null 2>&1 &
	toast "opened ${d##*/} in Explorer" "$MU"
}

do_edit() { # e / Enter on config
	need_wsl || return
	action_busy && return
	((SHEET == 2)) || {
		not_here e "edit works on the CONFIG sheet"
		return
	}
	sel_gi || return
	need_fx_off || return
	local i=$GI p n
	if ((K_DI[i] < 0)); then
		p=${K_PATH[$i]}
		term_open "Edit — .wslconfig"
		[[ -e $p ]] || printf '  %s%s does not exist yet; saving creates it.%s\n' "$DI" "$p" "$R"
		edit_file "$p"
		case $? in
		0) term_close ".wslconfig saved — K (wsl --shutdown) applies it" "$GR" ;;
		1) term_close ".wslconfig unchanged" ;;
		*) term_close "cannot edit $p" "$RE" ;;
		esac
		return
	fi
	n=${D_NAME[${K_DI[$i]}]}
	term_open "Edit — /etc/wsl.conf in $n"
	((D_RUN[K_DI[i]])) || printf '  %s%s starts for this.%s\n' "$DI" "$n" "$R"
	# As root, with the distro's own editor (nano when there, else vi).
	gate "edit /etc/wsl.conf in $n" || {
		term_close
		return
	}
	wsl_tty -d "$n" -u root -e sh -c 'if command -v nano >/dev/null 2>&1; then exec nano /etc/wsl.conf; fi; exec vi /etc/wsl.conf'
	act_log $? "wsl -d $n: edit /etc/wsl.conf"
	term_close "wsl.conf of $n — restart it (t twice) to apply"
}

do_view() { # v on config
	need_wsl || return
	action_busy && return
	((SHEET == 2)) || {
		not_here v "view works on the CONFIG sheet"
		return
	}
	sel_gi || return
	local i=$GI
	if [[ -z ${K_BODY[$i]} ]]; then
		toast "${K_NAME[$i]}: nothing to show (${K_ST[$i]})" "$YE"
		return
	fi
	term_open "View — ${K_NAME[$i]}"
	page printf '%s' "${K_BODY[$i]}"
	term_close
}

activate() { # Enter / o / second click
	if [[ $WSL != ok ]]; then
		start_scan
		return
	fi
	if ! sel_gi; then
		if ((SHEET == 0)); then
			do_import
		elif ((SHEET == 3)); then
			do_kali_install
		else
			start_scan "refreshed"
		fi
		return
	fi
	case $SHEET in
	0) do_shell ;;
	1) do_open_folder ;;
	2) do_edit ;;
	3)
		if kali_uninit "$GI"; then do_kali_first_run; else do_shell; fi
		;;
	esac
}

kali_host_arch() { # -> arm64 | amd64 | unknown (the host running the TUI)
	local a=${PROCESSOR_ARCHITECTURE:-${PROCESSOR_ARCHITEW6432:-}}
	[[ -z $a ]] && a=$(uname -m 2>/dev/null)
	case $a in
	arm64 | AArch64 | aarch64) printf 'arm64' ;;
	amd64 | x86_64 | AMD64 | X86_64) printf 'amd64' ;;
	*) printf 'unknown' ;;
	esac
}
KH_ARCH=$(kali_host_arch)

kali_sessions_armed() { # distro index : 0 when the S key manages Win-KeX sessions
	local i=$1
	[[ ${D_KALI[$i]:-no} == yes ]] && ((D_RUN[i])) && [[ ${D_KEX[$i]:-no} == yes ]]
}

do_kali_sessions() { # S on the KALI sheet : start/stop/reconnect/status/kill/password per mode
	need_wsl || return
	action_busy && return
	((SHEET == 3)) || {
		not_here S "Win-KeX sessions are for the KALI sheet"
		return
	}
	sel_distro || return
	need_fx_off || return
	local i=$DX n=${D_NAME[$DX]} prc=0 u ksm ksa ksr
	local -a ka=()
	[[ ${D_KALI[$i]:-no} == yes ]] || {
		not_here S "start Kali to confirm it is Kali (t)"
		return
	}
	((D_RUN[i])) || {
		not_here S "start Kali to manage Win-KeX (t)"
		return
	}
	[[ ${D_KEX[$i]:-no} == yes ]] || {
		not_here S "install Win-KeX first (w)"
		return
	}
	term_open "Win-KeX sessions — $n"
	kali_refresh_probe "$i" || prc=$?
	((prc == 1)) && D_KALI[$i]=no
	if ((prc != 0)); then
		term_close "could not refresh the Win-KeX state in $n — press r" "$YE"
		return
	fi
	kali_modes
	form_new
	form_add ksa "action" pick start "start | start-silent (no sound) | reconnect | stop | status (every mode) | kill (stuck sessions, every mode) | passwd (new password)" "start|start-silent|reconnect|stop|status|kill|passwd"
	form_add ksm "mode" pick "$KM_DEF" "$KM_HINT" "$KM_OPT"
	form_add ksr "run as root" yn n "root needs a second confirmation"
	form_run "Run" "" "" || {
		term_close "session cancelled"
		return
	}
	case $ksa in
	start)
		kali_kex_start "$i" "$ksm" y "$ksr"
		return
		;;
	start-silent)
		kali_kex_start "$i" "$ksm" n "$ksr"
		return
		;;
	esac
	u=${D_KUSER[$i]:-root}
	if [[ $ksr == y ]]; then
		kali_root_ok "$n" || return
		u=root
	fi
	ka=("--$ksm")
	# The address is part of what the enhanced password is stored under.
	[[ $ksm == esm && $KH_ARCH == arm64 ]] && ka+=(--ip)
	case $ksa in
	reconnect) kali_kex_window "$n" "$u" "$ksm" "${ka[@]}" --start-client ;;
	stop)
		if run_shown nt_nopc wsl.exe -d "$n" -u "$u" -e kex "--$ksm" --stop; then
			term_close "$ksm session stopped in $n" "$GR"
		else
			term_close "kex stopped no $ksm session of $u in $n" "$YE"
		fi
		;;
	status)
		run_read nt_nopc wsl.exe -d "$n" -u "$u" -e kex --status
		term_close "Win-KeX status of $n" "$MU"
		;;
	kill)
		confirm_yes "  End every Win-KeX session in $n (window, seamless, enhanced, sound, ssh-agent)? Unsaved work is lost. [y/N] " || {
			term_close "nothing ended"
			return
		}
		run_shown nt_nopc wsl.exe -d "$n" -u "$u" -e kex --kill
		# Its exit code is only the last pkill's: look instead.
		if ! kali_refresh_probe "$i"; then
			term_close "kex --kill ran; could not read the state of $n — press r" "$YE"
		elif ((D_KSWIN[i] || D_KSSL[i] || D_KSESM[i])); then
			term_close "a Win-KeX session still runs in $n — try it as root, or t to terminate" "$YE"
		else
			term_close "no Win-KeX session left in $n" "$GR"
		fi
		;;
	passwd)
		if [[ $ksm == sl ]]; then
			term_close "seamless mode has no password" "$YE"
		elif run_tty wsl_tty -d "$n" -u "$u" -e kex "${ka[@]}" --passwd; then
			term_close "$ksm password step finished in $n" "$GR"
		else
			term_close "could not change the $ksm password in $n" "$RE"
		fi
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
	KEY:u) do_upgrade ;;
	KEY:m) do_move ;;
	KEY:U) do_kali_set_user ;;
	KEY:S) do_kali_sessions ;;
	KEY:w) do_kali_kex ;;
	KEY:W) do_kali_kex_uninstall ;;
	KEY:t) do_toggle ;;
	KEY:D) do_default ;;
	KEY:E) do_export ;;
	KEY:A) do_auto ;;
	KEY:I)
		if ((SHEET == 3)); then do_kali_install; else do_import; fi
		;;
	KEY:d) do_unregister ;;
	KEY:p) do_kali_wt_profile ;;
	KEY:P) do_kali_wt_remove ;;
	KEY:c) do_compact ;;
	KEY:K) do_shutdown ;;
	KEY:e) do_edit ;;
	KEY:v) do_view ;;
	KEY:r)
		action_busy || {
			toast "" ""
			start_scan "refreshed"
		}
		;;
	esac
	return 0
}

# --- Non-interactive tables (work without lib/tui.sh) -----------------------
print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'wsl: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	js_open wsl
	js_val state "$WSL" error "$WSL_ERR" wsl_version "$WVER" kernel "$KVER"
	if [[ $WSL != ok ]]; then
		js_close
		[[ $WSL == other ]]
		return
	fi
	js_val host_memory_kb# "$HOST_KB" host_cpus# "$HOST_CPU" limit_memory_kb# "$WC_MEM" limit_cpus# "$WC_CPU" limit_swap_kb# "$WC_SWAP" \
		vm_memory_kb# "$VM_KB" vm_available_kb# "$VM_AV" limits_note "${WC_BAD[0]:-}"
	js_table distros
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		js_row name "${D_NAME[$i]}" state "${D_STATE[$i]}" wsl "${D_VER[$i]}" default? "$((D_DEF[i] ? 1 : 0))" \
			managed_by "${D_OWNER[$i]}" kali "${D_KALI[$i]:-no}" disk "${D_VHD[$i]}" disk_kb# "${D_KB[$i]}" free_kb# "${D_FREE[$i]}" \
			files_kb# "${D_IN[$i]}" data_disk "${D_EXT[$i]}" data_disk_kb# "${D_EKB[$i]}" memory_kb# "${D_MEM[$i]}" \
			growth_kb# "${D_GKB[$i]}" growth_days# "${D_GDAY[$i]}" export_every "${D_XEV[$i]}" export_state "${D_XST[$i]}" export_last "${D_XTX[$i]}"
	done
	js_table config
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		js_row name "${K_NAME[$i]}" state "${K_ST[$i]}" file "${K_PATH[$i]}"
	done
	js_close
}

print_plain() {
	local i st kb def
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "WSL MANAGER" "$TOOLBOX_VERSION"
	case $WSL in
	other)
		printf '  wsl: Windows only (%s)\n\n' "$WSL_ERR"
		return 0
		;;
	ok) ;;
	*)
		printf '  %s\n\n' "$WSL_ERR"
		return 1
		;;
	esac
	running_count
	printf '  WSL %s · kernel %s · %s running · config %s\n' "${WVER:-?}" "${KVER:-?}" "$RN" "${WCONF:--}"

	printf '\n  DISTROS (%s)\n' "${#D_NAME[@]}"
	printf '  %-24s %-12s %-3s %-7s %-8s %s\n' NAME STATE VER DEFAULT KALI MANAGED_BY
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		def=no
		((D_DEF[i])) && def=yes
		case ${D_KALI[$i]:-no} in
		yes) st="yes ${D_KOSVER[$i]:-}" ;;
		unknown) st="?" ;;
		*) st="-" ;;
		esac
		printf '  %-24s %-12s %-3s %-7s %-8s %s\n' "${D_NAME[$i]}" "${D_STATE[$i]}" "${D_VER[$i]}" "$def" "$st" "${D_OWNER[$i]:--}"
	done

	cand=0
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		[[ ${D_KALI[$i]:-no} != no ]] && cand=$((cand + 1))
	done
	printf '\n  KALI (%s)\n' "$cand"
	if ((cand)); then
		printf '  %-24s %-7s %-9s %-12s %s\n' NAME VERDICT VERSION USER KEX
		for ((i = 0; i < ${#D_NAME[@]}; i++)); do
			[[ ${D_KALI[$i]:-no} == no ]] && continue
			case ${D_KALI[$i]} in
			yes) verdict="yes ${D_KOSVER[$i]:-}" ;;
			unknown) verdict="?" ;;
			*) verdict="-" ;;
			esac
			printf '  %-24s %-7s %-9s %-12s %s\n' \
				"${D_NAME[$i]}" "$verdict" "${D_KOSVER[$i]:-}" "${D_KUSER[$i]:-}" "${D_KEX[$i]:-}"
		done
	else
		printf '  (none)\n'
	fi

	printf '\n  DISKS\n'
	printf '  %-24s %-9s %-9s %s\n' DISTRO SIZE_KB FREE_KB FILE
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		[[ -n ${D_VHD[$i]} ]] || continue
		printf '  %-24s %-9s %-9s %s\n' "${D_NAME[$i]}" "${D_KB[$i]:-?}" "${D_FREE[$i]:-?}" "${D_VHD[$i]}"
		[[ -n ${D_EKB[$i]} ]] && printf '  %-24s %-9s %-9s %s\n' "  its data" "${D_EKB[$i]}" "" "${D_EXT[$i]}"
	done

	printf '\n  LIMITS (KB)\n'
	printf '  %-10s %-12s %s\n' "" "WSL 2" "THIS PC"
	printf '  %-10s %-12s %s\n' memory "${WC_MEM:-?}" "${HOST_KB:-?}"
	printf '  %-10s %-12s %s\n' processors "${WC_CPU:-?}" "${HOST_CPU:-?}"
	printf '  %-10s %-12s %s\n' swap "${WC_SWAP:-?}" "-"
	[[ -n $VM_KB ]] && printf '  %-10s %-12s %s\n' "in use" "$((VM_KB - ${VM_AV:-0}))" "-"
	for st in ${WC_BAD[@]+"${WC_BAD[@]}"}; do printf '  %s\n' "$st"; done

	printf '\n  CONFIG (%s)\n' "${#K_NAME[@]}"
	printf '  %-36s %-8s %s\n' NAME STATE FILE
	for ((i = 0; i < ${#K_NAME[@]}; i++)); do
		st=${K_ST[$i]}
		[[ $st == unread ]] && st=stopped
		printf '  %-36s %-8s %s\n' "${K_NAME[$i]/ · / - }" "$st" "${K_PATH[$i]}"
	done
	printf '\n  %s\n\n' "Run ./cli.sh wsl in a terminal for the interactive UI."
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
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'wsl: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'wsl: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'wsl: ./cli.sh wsl --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="WSL MANAGER"
	TUI_DWG="WSL-025"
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
	WS_REC=1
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
	--export-now)
		export_now "${2:-}"
		exit $?
		;;
	-l | --list | --json)
		if [[ $1 == --json || ${2:-} == --json ]]; then print_json; else print_plain; fi
		exit $?
		;;
	"") ;;
	*)
		printf 'wsl: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
