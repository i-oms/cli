#!/usr/bin/env bash
# ============================================================================
#  WSL MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Distros, their disks and their config on Windows (WSL 1 and 2).
#  Sheets 01 distros   02 disks   03 config (.wslconfig, wsl.conf)
#  Keys   ↑↓ / j k  move        ←→ / Tab / h l  switch sheet
#         Enter  main action: open a shell · open the folder · edit
#         t start/terminate  D set default  K shut WSL down
#         E export to .tar  I import a .tar  d unregister (name typed)
#         c compact a disk (elevated shell)  e edit  v view
#         r refresh  / find  ? help  s settings
#         q quit;  from the toolbox: q / b back,  Q / Ctrl-C quit all
#  Mouse  click row = select · click again = Enter · wheel = scroll
#         click a sheet tab = switch
#  Flags  -l / --list   plain tables of every sheet (also used without a TTY)
#         -h / --help   this text
#  Env    WSL_CONFIG overrides the .wslconfig path; WSL_FIXTURES=DIR replays
#         recorded wsl.exe / reg.exe output (tests only)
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
# shellcheck source=../../lib/net.sh
[[ -r $NT_LIB ]] && . "$NT_LIB"
# wsl.exe writes UTF-16 unless told otherwise; every call here (and the
# messages an action shows) wants UTF-8. It only affects wsl.exe itself.
export WSL_UTF8=1
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_nopc() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$@"; }

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=3 # 0 distros  1 disks  2 config
SHEET=0
SEL_MEM=(0 0 0)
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
SUBTITLE="distros, disks, config"
SHEET_FULL=(DISTROS DISKS CONFIG)
SHEET_ABBR=(DIST DISK CONF)
SHEET_COUNTED=(1 1 1)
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

WVER=""  # WSL package version (wsl --version line 1)
KVER=""  # kernel version (line 2)
WCONF="" # the .wslconfig path (unix form)

# One entry per registered distro (scan_apply)
D_NAME=() D_STATE=() D_VER=() D_DEF=() D_RUN=() D_BASE=() D_VHD=()
D_KB=() D_FREE=() D_TOT=() D_UID=() D_FLAGS=() D_OWNER=()
# Config rows: K_DI = distro index (-1 = .wslconfig); K_ST present|absent|unread
K_NAME=() K_PATH=() K_DI=() K_ST=() K_BODY=()

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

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

# Emits: E|kind|text  W|wsl|kernel|wslconfig  D|name|state|ver|def|run|base|vhd|uid|flags|owner
#        Z|vhd|kb  F|dir|freekb|totalkb  K|name|path|di|state  B|row|line
scan_job() {
	if ! wsl_win; then
		printf 'E|other|WSL is a Windows feature: nothing to manage on this host.\n'
		return 0
	fi
	if [[ -z $FX ]] && ! command -v wsl.exe >/dev/null 2>&1; then
		printf 'E|missing|wsl.exe was not found: WSL is not installed (wsl --install, as administrator).\n'
		return 0
	fi
	local TD i j n nm st ver def run base vhd l f kb free tot cfg WV="" KV=""
	local -a vh=() dirs=()
	TD=$(mktemp -d "${TMPDIR:-/tmp}/wsl-scan.XXXXXX") || return 1
	# One batch: four forks in parallel, one wait.
	wsl_run list wsl.exe -l -v &
	wsl_run running wsl.exe -l --running -q &
	wsl_run version wsl.exe --version &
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

	cfg=${WSL_CONFIG:-}
	if [[ -z $cfg ]]; then
		if [[ -n ${USERPROFILE:-} ]]; then
			w2u "$USERPROFILE"
			cfg="$WU/.wslconfig"
		else
			cfg="$HOME/.wslconfig"
		fi
	fi
	printf 'W|%s|%s|%s\n' "$WV" "$KV" "$cfg"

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
	done
	for ((j = 0; j < ${#LV_NAME[@]}; j++)); do
		nm=${LV_NAME[$j]}
		[[ $seen == *" $nm "* ]] && continue
		run=0
		[[ $runs == *" $nm "* ]] && run=1
		owner_of "$nm"
		printf 'D|%s|%s|%s|%s|%s||||||%s\n' "$nm" "${LV_ST[$j]}" "${LV_VER[$j]}" "${LV_DEF[$j]}" "$run" "$OW"
	done

	# Disk sizes and the free space on their drives: two forks in parallel.
	if ((${#vh[@]})); then
		if [[ -n $FX ]]; then
			wsl_run ls :
			wsl_run df :
		else
			ls -ln -- "${vh[@]}" >"$TD/ls" 2>/dev/null &
			df -kP -- "${dirs[@]}" >"$TD/df" 2>/dev/null &
			wait
		fi
		while IFS= read -r l || [[ -n $l ]]; do
			for f in "${vh[@]}"; do
				[[ $l == *" $f" ]] || continue
				read -r _ _ _ _ kb _ <<<"$l"
				[[ $kb == *[!0-9]* || -z $kb ]] || printf 'Z|%s|%s\n' "$f" "$((kb / 1024))"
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
			else
				nt_nopc wsl.exe -d "$nm" -e cat /etc/wsl.conf >"$TD/conf.$nm" 2>/dev/null &
			fi
		fi
	done
	wait
	n=0
	for ((i = 0; i < ${#RG_NAME[@]}; i++)); do
		nm=${RG_NAME[$i]}
		[[ -n $nm ]] || continue
		n=$((n + 1))
		if [[ $runs != *" $nm "* ]]; then
			printf 'K|wsl.conf|/etc/wsl.conf|%s|unread\n' "$nm"
		elif [[ -s $TD/conf.$nm ]] && conf_body "$TD/conf.$nm"; then
			printf 'K|wsl.conf|/etc/wsl.conf|%s|present\n' "$nm"
			while IFS= read -r l; do printf 'B|%s|%s\n' "$n" "$l"; done <<<"$CB"
		else
			printf 'K|wsl.conf|/etc/wsl.conf|%s|absent\n' "$nm"
		fi
	done
	rm -rf -- "$TD"
	return 0
}

scan_apply() { # stdin: scan_job output
	local line tag a b c d e f g h i j got=0 k
	D_NAME=() D_STATE=() D_VER=() D_DEF=() D_RUN=() D_BASE=() D_VHD=()
	D_KB=() D_FREE=() D_TOT=() D_UID=() D_FLAGS=() D_OWNER=()
	K_NAME=() K_PATH=() K_DI=() K_ST=() K_BODY=()
	WSL=ok WSL_ERR=""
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
		W) WVER=$a KVER=$b WCONF=$c got=1 ;;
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
			;;
		Z)
			for ((k = 0; k < ${#D_VHD[@]}; k++)); do [[ ${D_VHD[$k]} == "$a" ]] && D_KB[k]=$b; done
			;;
		F)
			for ((k = 0; k < ${#D_BASE[@]}; k++)); do
				[[ ${D_BASE[$k]} == "$a" ]] && D_FREE[k]=$b D_TOT[k]=$c
			done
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
		esac
	done
	((got)) || return 1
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

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i aux st up lo=abcdefghijklmnopqrstuvwxyz n=0 nocase=0
	for ((i = 0; i < ${#D_VHD[@]}; i++)); do [[ -n ${D_VHD[$i]} ]] && n=$((n + 1)); done
	CNT=("${#D_NAME[@]}" "$n" "${#K_NAME[@]}")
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
				add_row "$i" "${D_NAME[$i]}" "${D_STATE[$i]}" "$SC" "$aux" \
					"${D_NAME[$i]} ${D_STATE[$i]} v${D_VER[$i]} ${D_OWNER[$i]}"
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
				add_row "$i" "${K_NAME[$i]}" "$st" "$SC" "" "${K_NAME[$i]} ${K_BODY[$i]}"
			done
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

prim_label() { # -> PRIM, what Enter does for the selection
	if [[ $WSL != ok ]]; then
		PRIM=retry
		return
	fi
	if ! sel_gi; then
		PRIM=refresh
		((SHEET == 0)) && PRIM="import a .tar"
		return
	fi
	case $SHEET in
	0) PRIM="open a shell" ;;
	1) PRIM="open the folder" ;;
	2) PRIM=edit ;;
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

det_empty() {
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

det_distro() {
	local i=$1 st
	det_head "${D_NAME[$i]}"
	state_code "$i"
	det_state "$SC" "${D_STATE[$i]}"
	det_field version "WSL ${D_VER[$i]}"
	((D_DEF[i])) && det_field default "yes (wsl.exe with no -d)"
	if [[ -n ${D_OWNER[$i]} ]]; then
		det_field managed "by ${D_OWNER[$i]}"
		dl_wrap "$YE" "Stopping or removing it breaks ${D_OWNER[$i]}."
	fi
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
	if [[ -n ${D_UID[$i]} ]]; then
		st=${D_UID[$i]}
		[[ $st == 0 ]] && st+=" (root)"
		det_field uid "$st"
	fi
	flags_text "${D_FLAGS[$i]}"
	[[ -n $FT ]] && det_field flags "$FT"
	cta_mark
	dl_cta "$SC" "${D_STATE[$i]}" "open a shell"
	if ((D_RUN[i])); then
		dl_keys "t|terminate" "D|default" "E|export" "d|unregister" "K|shutdown"
	else
		dl_keys "t|start" "D|default" "E|export" "d|unregister" "c|compact"
	fi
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
	dl_keys "c|compact" "E|export" "K|shutdown"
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
	esac
	det_trim "${1:-0}"
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") ---------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("t|start/stop" "D|default" "E|export" "I|import" "d|unregister" "K|shutdown" "c|compact") ;;
	1) KK=("c|compact" "E|export" "K|shutdown") ;;
	2) KK=("e|edit" "v|view" "K|shutdown") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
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
	SHOWN=""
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
		"${B}PgUp PgDn${R}      jump one page"
		"${B}g${R} / ${B}G${R}          first / last"
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}3${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R}              refresh"
		""
		"${A}distros${R}        ${B}Enter${R} shell ${DI}·${R} ${B}t${R} start/terminate ${DI}·${R} ${B}D${R} default"
		"               ${B}E${R} export .tar ${DI}·${R} ${B}I${R} import .tar ${DI}·${R} ${B}d${R} unregister"
		"${A}disks${R}          ${B}Enter${R} open folder ${DI}·${R} ${B}c${R} compact (elevated)"
		"${A}config${R}         ${B}e${R} edit ${DI}·${R} ${B}v${R} view"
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
	0 | 1) DX=$GI ;;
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
	((SHEET == 0)) || {
		not_here D "set the default on the DISTROS sheet"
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
	((SHEET <= 1)) || {
		not_here E "export works on distros and disks"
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
	if run_shown nt_nopc wsl.exe --export "$n" "$WP" && mv -- "$f.part" "$f"; then
		printf '  saved %s\n' "$f"
		term_close "$n exported to $f" "$GR"
	else
		rm -f -- "$f.part"
		term_close "export of $n failed" "$RE"
	fi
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
	n=${f##*/}
	n=${n%%.tar*}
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
	mkdir -p -- "$dir" || {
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

do_unregister() { # d : the name typed
	need_wsl || return
	action_busy && return
	((SHEET == 0)) || {
		not_here d "unregister works on the DISTROS sheet"
		return
	}
	sel_distro || return
	need_fx_off || return
	local n=${D_NAME[$DX]} a
	term_open "Unregister — $n"
	[[ -n ${D_OWNER[$DX]} ]] && printf '  %s%s is managed by %s: remove it there instead, or that app breaks.%s\n\n' "$YE" "$n" "${D_OWNER[$DX]}" "$R"
	printf '  %sThis deletes %s and its disk for good:%s\n' "$RE" "$n" "$R"
	printf '    %s\n' "${D_VHD[$DX]:-${D_BASE[$DX]:-its files}}"
	printf '  %sEvery file inside it is gone. E exports a .tar first if you may want it back.%s\n\n' "$DI" "$R"
	ask a "  Type the name ($n) to unregister: "
	if [[ $a != "$n" ]]; then
		printf '  cancelled — nothing removed.\n'
		term_close "unregister cancelled"
		return
	fi
	printf '\n'
	if run_shown nt_nopc wsl.exe --unregister "$n"; then term_close "$n unregistered" "$GR"; else term_close "could not unregister $n" "$RE"; fi
}

do_compact() { # c : diskpart compact vdisk, after wsl --shutdown
	need_wsl || return
	action_busy && return
	((SHEET <= 1)) || {
		not_here c "compact works on distros and disks"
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
	wsl_tty -d "$n" -u root -e sh -c 'if command -v nano >/dev/null 2>&1; then exec nano /etc/wsl.conf; fi; exec vi /etc/wsl.conf'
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
		if ((SHEET == 0)); then do_import; else start_scan "refreshed"; fi
		return
	fi
	case $SHEET in
	0) do_shell ;;
	1) do_open_folder ;;
	2) do_edit ;;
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
	KEY:D) do_default ;;
	KEY:E) do_export ;;
	KEY:I) do_import ;;
	KEY:d) do_unregister ;;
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
	printf '  %-24s %-12s %-3s %-7s %s\n' NAME STATE VER DEFAULT MANAGED_BY
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		def=no
		((D_DEF[i])) && def=yes
		printf '  %-24s %-12s %-3s %-7s %s\n' "${D_NAME[$i]}" "${D_STATE[$i]}" "${D_VER[$i]}" "$def" "${D_OWNER[$i]:--}"
	done

	printf '\n  DISKS\n'
	printf '  %-24s %-9s %-9s %s\n' DISTRO SIZE_KB FREE_KB FILE
	for ((i = 0; i < ${#D_NAME[@]}; i++)); do
		[[ -n ${D_VHD[$i]} ]] || continue
		printf '  %-24s %-9s %-9s %s\n' "${D_NAME[$i]}" "${D_KB[$i]:-?}" "${D_FREE[$i]:-?}" "${D_VHD[$i]}"
	done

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
