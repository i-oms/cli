#!/usr/bin/env bash
# ============================================================================
#  STORAGE  (part of CLI TOOLBOX; shows the toolbox release version)
#  Disks and their health, RAID, LVM, mounts, live I/O and network shares
#  Keys   ↑↓ / j k  move     ←→ / Tab / 1-7  sheet     Enter / o  open
#         t mount / unmount   i new (fstab line, volume, snapshot, NFS mount)
#         e edit an fstab line   d remove (fstab line, snapshot)
#         x extend a volume or a partition   c trim   R scrub / RAID check
#         T disk self-test, fstab test   v raw output   U restore fstab   O disk tool
#         r rescan   / find   ? help   s settings
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Mouse  click tab/row · click again = Enter · wheel = scroll
#  Flags  -l / --list [--json]  every sheet as text
#         --check [NAME]…   smart, raid, scrub, lvm, mounts, shares; exit 0-3
#         -h / --help  this
#  Env    STO_SCRUB_DAYS=40  STO_RISE_DAYS=30 (an error counter that rose)
#         STO_THIN_WARN=80 STO_THIN_CRIT=95 (% of a thin pool or snapshot)
#  Needs  root (or sudo) for SMART and LVM and for changes; changes: Linux only
#  Config backups/, state/ next to this script
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Storage needs bash."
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
STATE_DIR=${STO_STATE:-"${SCRIPT_DIR}/state"}
FX=${STO_FIXTURES:-}
SR=${FX:+$FX/root} # in front of /proc, /sys and /etc: saved copies of them
TMO=${STO_TMO:-15}
[[ $TMO =~ ^[1-9][0-9]{0,3}$ ]] || TMO=15

TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
for _l in util check net dates files rows; do
	# shellcheck disable=SC1090
	[[ -r ${TUI_LIB%/*}/$_l.sh ]] && . "${TUI_LIB%/*}/$_l.sh"
done
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$ROOT_DIR"

NUM() { if [[ ${!1:-} =~ ^[0-9]{1,6}$ ]]; then printf -v "$1" '%s' "$((10#${!1}))"; else printf -v "$1" '%s' "$2"; fi; }
NUM STO_SCRUB_DAYS 40
NUM STO_RISE_DAYS 30
NUM STO_THIN_WARN 80
NUM STO_THIN_CRIT 95
# shellcheck disable=SC2034
WF_DIR=${STO_BACKUPS:-"${SCRIPT_DIR}/backups"} # lib/files.sh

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
TUI_NAME="Storage"
SUBTITLE="disks, arrays, volumes, mounts and shares"
SHEET_FULL=(DEVICES SMART RAID LVM MOUNTS IO SHARES)
SHEET_ABBR=(DEV SMA RAI LVM MNT IO SHR)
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
IDLE_EVERY=1 # the IO sheet refreshes itself
# The rows and facts: lib/rows.sh. bad = the worst finding, for the header.
FACTS="bad host root"
for _l in $FACTS; do printf -v "F_$_l" '%s' ""; done
NOW0=0 # epoch when SECONDS was 0
if [[ -n ${EPOCHSECONDS:-} ]]; then NOW0=$((EPOCHSECONDS - SECONDS)); else NOW0=$(($(date +%s) - SECONDS)); fi
OSK=linux
case $OSTYPE in darwin*) OSK=macos ;; msys* | cygwin*) OSK=windows ;; linux*) ;; *) OSK=other ;; esac
[[ -n $FX && -r $FX/os ]] && read -r OSK <"$FX/os"

# --- Scan ---------------------------------------------------------------------
cap() { # name cmd…
	local n=$1
	shift
	[[ -n $FX ]] || ut_cap "$TD" "$n" "$TMO" "$@"
}
PRIV=()
capr() { # name cmd… : needs root; a scan never asks for a password
	local n=$1
	shift
	[[ -n $FX || $PRIV == none ]] || cap "$n" ${PRIV[@]+"${PRIV[@]}"} "$@"
}
rc_of() { ut_rc "$TD" "$1"; } # name -> RCN
have() { [[ -n $FX ]] || command -v "$1" >/dev/null 2>&1 || [[ -x /sbin/$1 || -x /usr/sbin/$1 ]]; }

bad() { # level name text : a --check finding; the first problem is the header's
	rw_chk "$1" "$2" "$3"
	[[ $1 == crit || $1 == warn ]] || return 0
	[[ -n $BAD && ! ($1 == crit && $BAD != crit*) ]] && return 0
	BAD="$1 $3"
}
bytes() { # bytes -> KBH
	if [[ $1 =~ ^[0-9]{1,18}$ ]]; then
		kb_human $(($1 / 1024))
		[[ $KBH =~ ^([0-9]{4,})\.[0-9]G$ ]] && KBH="$((BASH_REMATCH[1] / 1024)).$((BASH_REMATCH[1] % 1024 * 10 / 1024))T"
	else KBH="?"; fi
}

unesc() { # var : \040 and the like of /proc/mounts and fstab -> characters
	[[ ${!1} == *\\* ]] || return 0
	local s=${!1}
	s=${s//\\040/ }
	s=${s//\\011/$'\t'}
	s=${s//\\012/ }
	printf -v "$1" '%s' "${s//\\134/\\}"
}

slashes() { # var : /home/ and /srv//data are /home and /srv/data
	local s=${!1}
	while [[ $s == *//* ]]; do s=${s//\/\//\/}; done
	[[ $s == /?* ]] && s=${s%/}
	printf -v "$1" '%s' "$s"
}

load_mounts() { # -> M_DEV M_MP M_TY M_OP
	local a b c d
	M_DEV=() M_MP=() M_TY=() M_OP=()
	[[ -r $SR/proc/mounts ]] || return 0
	while read -r a b c d _; do
		unesc a
		unesc b
		M_DEV+=("$a") M_MP+=("$b") M_TY+=("$c") M_OP+=("$d")
	done <"$SR/proc/mounts"
}

load_fstab() { # [ask] -> S_SPEC S_MP S_TY S_OP S_LN, one per line that mounts something ; ask: also as root, 1 = said
	local l a b c d
	S_SPEC=() S_MP=() S_TY=() S_OP=() S_LN=()
	WF_OLD=""
	if [[ -n ${1:-} ]]; then wf_get "$SR/etc/fstab" || return 1; elif [[ -r $SR/etc/fstab ]]; then WF_OLD=$(cat "$SR/etc/fstab"); fi
	while IFS= read -r l || [[ -n $l ]]; do
		read -r -a a_ <<<"$l"
		[[ ${#a_[@]} -ge 3 && ${a_[0]} != \#* ]] || continue
		a=${a_[0]} b=${a_[1]} c=${a_[2]} d=${a_[3]:-defaults}
		unesc b
		slashes b
		S_SPEC+=("$a") S_MP+=("$b") S_TY+=("$c") S_OP+=("$d") S_LN+=("${a_[*]}")
	done < <(printf '%s' "$WF_OLD")
}

lb() { # line key -> V, a value of lsblk -P
	V=" $1"
	if [[ $V == *" $2=\""* ]]; then
		V=${V#*" $2=\""}
		V=${V%%\"*}
		[[ $V == *\\x* ]] && printf -v V '%b' "$V"
		V=${V%"${V##*[![:space:]]}"}
	else V=""; fi
}

load_blk() { # -> L_NAME L_K L_P L_TY L_SZ L_FS L_LBL L_UU L_MP L_MOD L_SER L_ROT L_TRAN L_PU
	local l k ids=""
	L_NAME=() L_K=() L_P=() L_TY=() L_SZ=() L_FS=() L_LBL=() L_UU=() L_MP=() L_MOD=() L_SER=() L_ROT=() L_TRAN=() L_PU=()
	[[ -r $TD/lsblk ]] || return 0
	[[ -r $TD/blkid ]] && ids=$'\n'$(cat "$TD/blkid")
	while IFS= read -r l; do
		[[ $l == *'NAME="'* ]] || continue
		lb "$l" FSTYPE
		if [[ -z $V && -n $ids ]]; then # without udev lsblk knows no file system
			lb "$l" NAME
			k=${ids#*$'\n'/dev/"$V": }
			[[ $k == "$ids" ]] && k=${ids#*$'\n'/dev/mapper/"$V": }
			if [[ $k != "$ids" ]]; then
				k=" ${k%%$'\n'*}"
				lb "$k" TYPE
				l=${l/ FSTYPE=\"\"/ FSTYPE=\"$V\"}
				lb "$k" UUID
				l=${l/ UUID=\"\"/ UUID=\"$V\"}
			fi
		fi
		lb "$l" TYPE
		k=$V
		lb "$l" FSTYPE
		[[ $k == loop && ($V == squashfs || -z $V) ]] && continue # snaps, empty loops
		L_TY+=("$k") L_FS+=("$V")
		lb "$l" NAME && L_NAME+=("$V")
		lb "$l" KNAME && L_K+=("$V")
		lb "$l" PKNAME && L_P+=("$V")
		lb "$l" SIZE && L_SZ+=("$V")
		lb "$l" LABEL && L_LBL+=("$V")
		lb "$l" UUID && L_UU+=("$V")
		lb "$l" MOUNTPOINT && L_MP+=("$V")
		lb "$l" MODEL && L_MOD+=("$V")
		lb "$l" SERIAL && L_SER+=("$V")
		lb "$l" ROTA && L_ROT+=("$V")
		lb "$l" TRAN && L_TRAN+=("$V")
		lb "$l" PARTUUID && L_PU+=("$V")
	done <"$TD/lsblk"
}

used_of() { # mount point -> US ("43% of 97.5G used" or ""), UP ; KBH stays
	local i KBH
	US="" UP=""
	for ((i = 0; i < ${#D_MP[@]}; i++)); do
		[[ ${D_MP[$i]} == "$1" ]] || continue
		UP=${D_PC[$i]%\%}
		bytes $((D_SZ[i] * 1024))
		US="$UP% of $KBH used"
		return
	done
}
load_df() { # -> D_MP D_SZ D_PC
	local b c d
	D_MP=() D_SZ=() D_PC=()
	[[ -r $TD/df ]] && while read -r _ b _ _ c d; do
		[[ $b =~ ^[1-9][0-9]*$ && $c == *% ]] || continue
		D_MP+=("$d") D_SZ+=("$b") D_PC+=("$c")
	done <"$TD/df"
}

age_of() { # "Sun Dec 14 00:24:13 2026" -> AG, days ago ("" = no date)
	local m d y n=0 x
	AG=""
	[[ $1 =~ ([A-Z][a-z][a-z])\ +([0-9]{1,2})\ [0-9:]+\ ([0-9]{4}) ]] || return 0
	m=${BASH_REMATCH[1]} d=$((10#${BASH_REMATCH[2]})) y=${BASH_REMATCH[3]}
	for x in Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec; do
		n=$((n + 1))
		[[ $x == "$m" ]] && break
	done
	dt_civil "$y" "$n" "$d"
	AG=$(((NOW0 + SECONDS) / 86400 - CIV))
	((AG < 0)) && AG=0
	return 0
}

# SMART error counters are kept in state/smart (serial|name|value|when it rose|from):
# a counter that stands still is old damage, one that rises is a dying disk.
rise_of() { # serial name value -> RISE, "" when it did not rise lately
	local s=${1//[| ]/_} l a b c d now=$((NOW0 + SECONDS)) rest="" old="" at=0 from=""
	RISE=""
	while IFS='|' read -r a b c d l; do
		[[ -n $a ]] || continue
		if [[ $a == "$s" && $b == "$2" ]]; then
			old=$c at=${d//[!0-9]/} from=$l
		else rest+="$a|$b|$c|$d|$l"$'\n'; fi
	done <<<"$SMS"
	at=${at:-0}
	if [[ $old =~ ^[0-9]{1,15}$ ]] && (($3 > old)); then at=$now from=$old; fi
	SMS="$rest$s|$2|$3|$at|$from"
	((at && now - at < STO_RISE_DAYS * 86400)) || return 0
	if ((now - at < 86400)); then l="today"; else l="$(((now - at) / 86400)) days ago"; fi
	RISE="rose from $from to $3 ($l)"
}

smart_of() { # disk : the output of smartctl -> SMART rows; SMAP gets a summary
	local dev=$1 f=$TD/smart.$1 l k v a b st="" model="" ser="" hrs="" temp="" wear="" test="" tc=d n note c worst="" mode="" spare=""
	local -a r=()
	rc_of "smart.$dev"
	if [[ ! -r $f ]]; then
		if [[ $PRIV == none ]]; then n="needs root" k="run it as root, or allow sudo without a password"; else n="no smartctl" k="install smartmontools"; fi
		rw_grp 1 "$dev"
		rw_row 1 smart Health "/dev/$dev" "$n" d "" "$k"
		SMNO="$n"
		return
	fi
	r=()
	while IFS= read -r l; do
		l=${l%"${l##*[![:space:]]}"}
		v=${l#*:}
		v=${v#"${v%%[![:space:]]*}"}
		case $l in
		"Device Model:"* | "Model Number:"* | "Product:"*) model=$v ;;
		"Serial Number:"* | "Serial number:"*) ser=$v ;;
		*"self-assessment test result:"* | "SMART Health Status:"*) st=${l##*: } ;;
		"SMART support is: Unavailable"* | "SMART support is:"*"Unavailable"*) st=none ;;
		"SMART support is:"*Disabled*) st=off ;;
		*"is in STANDBY"* | *"is in SLEEP"*) st=asleep ;;
		"Critical Warning:"*) [[ $v == 0x00 ]] || r+=("Critical warning|$v|r|the drive itself reports a problem (spare, temperature, reliability or read-only)") worst="critical warning $v" ;;
		"Temperature:"* | "Current Drive Temperature:"*) temp=${v%% *} ;;
		"Available Spare:"*) spare=${v%\%} ;;
		"Available Spare Threshold:"*)
			c=g
			[[ $spare =~ ^[0-9]+$ && ${v%\%} =~ ^[0-9]+$ ]] && ((spare <= ${v%\%})) && c=r worst="spare blocks used up"
			r+=("Spare blocks|$spare%|$c|failing from $v")
			;;
		"Percentage Used:"*) wear=${v%\%} ;;
		"Power On Hours:"*) hrs=${v//[!0-9]/} ;;
		"Unsafe Shutdowns:"*) r+=("Unsafe shutdowns|$v|d|power cuts, or a disk that was pulled") ;;
		"Media and Data Integrity Errors:"*)
			v=${v//[!0-9]/}
			c=g note="data the drive could not read back"
			if ((${v:-0})); then
				c=y
				rise_of "$ser" media "$v"
				[[ -n $RISE ]] && c=r note="$RISE: back up now" && bad warn smart "$dev: media errors $RISE"
				[[ -z $RISE ]] && note+=", from the past"
			else rise_of "$ser" media 0; fi
			r+=("Media errors|${v:-0}|$c|$note")
			;;
		"# 1 "* | " 0 "*[A-Z]*) [[ -z $test ]] && test=${l:4} ;;
		"No self-tests have been logged"* | "No Self-tests Logged"*) test=never ;;
		*"No self-test in progress"*) ;;
		"Elements in grown defect list:"*)
			v=${v//[!0-9]/} c=g note="sectors replaced by spare ones"
			if ((${#v} < 16 && ${v:-0})); then
				c=y
				rise_of "$ser" grown "$v"
				[[ -n $RISE ]] && c=r note="$RISE: back up now" && bad warn smart "$dev: grown defects $RISE"
			else rise_of "$ser" grown 0; fi
			r+=("Grown defects|${v:-0}|$c|$note")
			;;
		"Self-test routine in progress"* | *"self-test in progress"* | *"Self-test status: "*[Ii]"n progress"*) test=running ;;
		*%*"of test remaining"*) mode="${l#"${l%%[![:space:]]*}"}" ;;
		*" 0x"*)
			read -r a k _ v _ b _ <<<"$l" # ID NAME FLAG VALUE WORST THRESH TYPE UPDATED WHEN_FAILED RAW
			read -r -a a_ <<<"$l"
			[[ $a =~ ^[0-9]+$ && ${#a_[@]} -ge 10 && $v =~ ^[0-9]+$ ]] || continue
			n=${a_[9]//[!0-9]*/}
			n=${n:-0}
			((${#n} > 15)) && n=0
			case ${a_[8]} in
			FAILING_NOW)
				r+=("$k|$v|r|under its limit of $b now: the maker says that it fails")
				worst="$k is under its limit"
				continue
				;;
			[Ii]n_the_past) r+=("$k|$v|y|was under its limit of $b once") ;;
			esac
			case $a in
			9) hrs=$n ;;
			190 | 194) temp=$n ;;
			177 | 202 | 231 | 233 | 169 | 173) [[ -z $wear ]] && ((v <= 100)) && wear=$((100 - v)) ;;
			5 | 187 | 196 | 197 | 198 | 199)
				case $a in
				5) note="sectors replaced by spare ones" ;;
				187) note="errors the disk could not correct" ;;
				196) note="attempts to replace a sector" ;;
				197) note="sectors that could not be read and wait for a write" ;;
				198) note="sectors that could not be read in a test" ;;
				199) note="transfer errors: usually the cable" ;;
				esac
				c=g
				rise_of "$ser" "$k" "$n"
				if [[ -n $RISE ]]; then
					c=r note+="; $RISE"
					[[ $a == 199 ]] && c=y
					bad warn smart "$dev: $k $RISE"
				elif ((n)); then
					c=y
					case $a in 197 | 198) bad warn smart "$dev: $n unreadable sectors ($k)" ;; *) note+=", from the past" ;; esac
				fi
				r+=("$k|$n|$c|$note")
				;;
			esac
			;;
		esac
	done <"$f"
	rw_grp 1 "$dev${model:+ · $model}"
	case $st in
	PASSED | OK) a=passed c=g note="the disk's own verdict; it misses many failures, so look at the counters too" ;;
	none) a="no SMART" c=d note="a virtual disk, or a bridge that hides it" ;;
	off) a="switched off" c=y note="smartctl -s on /dev/$dev switches it on" ;;
	asleep) a=asleep c=d note="spun down, not woken for this" ;;
	"" | UNKNOWN*)
		a=unknown c=d note="smartctl gave no verdict (exit code $RCN)"
		while IFS= read -r l; do [[ $l == *"Unable to detect"* || $l == *failed:* || $l == *"Unknown USB"* ]] && note=$l; done <"$f"
		[[ $note == *"Permission denied"* ]] && a="needs root"
		;;
	*) a=FAILING c=r note="the disk says that it fails: back up now, replace it" worst=${worst:-"it says that it fails"} ;;
	esac
	[[ -n $worst && $c != r ]] && a=failing c=r
	rw_row 1 smart Health "/dev/$dev" "$a" "$c" "$ser" "$note"
	if [[ $c == r ]]; then bad crit smart "$dev: $worst"; elif [[ $c == g ]]; then bad ok smart "$dev: passed"; fi
	[[ $a == unknown || $a == "needs root" ]] && SMNO=$a
	SMAP+="$dev:SMART $a"
	if [[ $temp =~ ^[0-9]{1,3}$ ]] && ((temp)); then
		((temp >= 60)) && tc=y
		((temp >= 80)) && tc=r
		rw_row 1 smart Temperature "/dev/$dev" "$temp °C" "$tc"
		SMAP+=" · $temp °C"
	fi
	if [[ $wear =~ ^[0-9]{1,3}$ ]]; then
		c=g
		((wear >= 80)) && c=y
		((wear >= 100)) && c=r
		rw_row 1 smart Wear "/dev/$dev" "$wear%" "$c" "" "of the writes the maker promises"
		SMAP+=" · $wear% worn"
	fi
	[[ $hrs =~ ^[0-9]{1,9}$ ]] && rw_row 1 smart "Power-on time" "/dev/$dev" "$hrs h" d "" "$((10#$hrs / 8760))y $((10#$hrs % 8760 / 24))d"
	SMAP+="|"
	for l in ${r[@]+"${r[@]}"}; do
		IFS='|' read -r k v c note <<<"$l"
		rw_row 1 smart "$k" "/dev/$dev" "$v" "$c" "" "$note"
	done
	case $test in
	"") ;;
	never) rw_row 1 smart Self-test "/dev/$dev" never d "" "T starts one" ;;
	running) rw_row 1 smart Self-test "/dev/$dev" running y "" "$mode" ;;
	*[Cc]ompleted*without*) rw_row 1 smart Self-test "/dev/$dev" passed g "" "last: ${test#"${test%%[![:space:]]*}"}" ;;
	*[Ff]ail*)
		rw_row 1 smart Self-test "/dev/$dev" FAILED r "" "last: ${test#"${test%%[![:space:]]*}"}"
		bad crit smart "$dev: the last self-test failed"
		;;
	*Completed*"["*) rw_row 1 smart Self-test "/dev/$dev" passed g "" "last: ${test#"${test%%[![:space:]]*}"}" ;; # SAS
	*) rw_row 1 smart Self-test "/dev/$dev" other d "" "last: ${test#"${test%%[![:space:]]*}"}" ;;
	esac
}

lin_devices() {
	local i j d ind v c n x
	local -a dep=()
	if ((! ${#L_K[@]})); then
		rw_row 0 none "Block devices" "" unknown d "" "lsblk gave no answer (package util-linux)"
		return
	fi
	for ((i = 0; i < ${#L_K[@]}; i++)); do
		d=0
		for ((j = i - 1; j >= 0; j--)); do [[ -n ${L_P[$i]} && ${L_K[$j]} == "${L_P[$i]}" ]] && d=$((dep[j] + 1)) && break; done
		dep+=("$d")
		printf -v ind '%*s' $((d * 2)) ""
		bytes "${L_SZ[$i]}"
		c=d n=${L_TY[$i]}
		x=${L_P[$i]}
		if [[ ${L_TY[$i]} == disk ]]; then
			[[ -n ${L_MOD[$i]} ]] && n+=" · ${L_MOD[$i]}"
			[[ -n ${L_TRAN[$i]} ]] && n+=" · ${L_TRAN[$i]}"
			[[ ${L_ROT[$i]} == 0 ]] && n+=" · SSD"
			if [[ "|$SMAP" == *"|${L_K[$i]}:"* ]]; then
				v="|$SMAP"
				v=${v#*"|${L_K[$i]}:"}
				v=${v%%|*}
				n+=" · $v"
				c=g
				[[ $v == *FAILING* || $v == *failing* ]] && c=r
			fi
			[[ -n ${L_SER[$i]} ]] && n+=" · serial ${L_SER[$i]}"
		fi
		if [[ -n ${L_FS[$i]} ]]; then
			n+=" · ${L_FS[$i]}"
			[[ -n ${L_LBL[$i]} ]] && n+=" \"${L_LBL[$i]}\""
			[[ ${L_TY[$i]} == disk ]] || c=g
		fi
		if [[ -n ${L_MP[$i]} ]]; then
			used_of "${L_MP[$i]}"
			n+=" · on ${L_MP[$i]}${US:+, $US}"
			[[ -n $UP ]] && ((UP >= 95)) && c=y
		elif [[ ${L_FS[$i]} =~ ^(ext[234]|xfs|btrfs|vfat|ntfs.*|exfat)$ ]]; then n+=" · not mounted"; fi
		v=/dev/${L_K[$i]}
		[[ ${L_K[$i]} == dm-* ]] && v=/dev/mapper/${L_NAME[$i]}
		rw_row 0 "${L_TY[$i]}" "$ind${L_NAME[$i]}" "$v" "$KBH" "$c" "$x" "$n"
	done
}

lin_md() {
	local d m lv st deg act done_ n f c s x tot note any=0
	for d in "$SR"/sys/block/md*/md; do
		[[ -d $d ]] || continue
		m=${d%/md} m=${m##*/} any=1
		rw_rd "$d/metadata_version" && x=$V
		rw_rd "$d/level" && lv=$V
		rw_rd "$d/array_state" && st=$V
		[[ $x == external:* && -z $lv ]] && continue # an Intel / DDF container: its arrays have rows of their own
		rw_rd "$d/degraded" && deg=${V:-0}
		rw_rd "$d/raid_disks" && n=$V
		rw_rd "$d/sync_action" && act=${V:-idle}
		rw_rd "$d/sync_completed" && done_=$V
		c=g x=$st note="$lv, $n disks"
		if [[ $done_ =~ ^([0-9]+)\ /\ ([1-9][0-9]*)$ ]]; then
			x="$((BASH_REMATCH[1] * 100 / BASH_REMATCH[2]))%"
			rw_rd "$d/sync_speed"
			[[ $V =~ ^[0-9]+$ ]] && kb_human "$V" && x+=" at $KBH/s"
			note+=" · $act $x"
			x=$act c=y
		elif [[ $act != idle ]]; then x=$act c=y; fi
		if [[ $deg =~ ^[1-9] ]]; then
			c=r x=degraded note="$deg of its disks missing · $note"
			bad crit raid "$m is degraded ($deg missing)$([[ $act == recover ]] && printf ', rebuilding')"
		elif [[ $st == inactive || $st == clear || $st == broken ]]; then
			c=r
			bad crit raid "$m is $st"
		else bad ok raid "$m: $x"; fi
		rw_rd "$d/mismatch_cnt"
		[[ $V =~ ^[1-9] ]] && note+=" · $V sectors differed in the last check"
		rw_row 2 md "$m" "$m" "$x" "$c" "$act" "$note"
		for f in "$d"/dev-*; do
			[[ -d $f ]] || continue
			rw_rd "$f/state"
			s=${V:-unknown} tot=d
			case $s in *faulty*) tot=r ;; *in_sync*) tot=g ;; esac
			rw_row 2 none "  ${f##*/dev-}" "" "${s//_/ }" "$tot" "" "member of $m"
		done
	done
	return 0
}

scrub_row() { # name date-text always(0/1) : scrub finding -> SC (note), SCC
	age_of "$2"
	SCC=g
	if [[ -z $AG ]]; then
		SC="no finished scrub" SCC=y
		(($3)) && bad warn scrub "$1 has no finished scrub"
	elif ((AG > STO_SCRUB_DAYS)); then
		SC="last scrub $AG days ago" SCC=y
		bad warn scrub "$1: the last scrub is $AG days old"
	else
		SC="last scrub $AG days ago"
		bad ok scrub "$1: $AG days ago"
	fi
}

zfs_flush() {
	local a b c d e f g sz="" k=g n
	[[ -n $zp ]] || return 0
	[[ -r $TD/zlist ]] && while IFS=$'\t' read -r a b c d e f g; do
		[[ $a == "$zp" ]] || continue
		bytes "$b"
		sz="$KBH, ${e%\%}% used"
		[[ ${e%\%} =~ ^[0-9]+$ ]] && ((${e%\%} >= 80)) && k=y sz+=" (ZFS gets slow from 80%)"
	done <"$TD/zlist"
	case $zst in ONLINE) if [[ -n $zmerr ]]; then k=y && bad warn raid "$zp: read, write or checksum errors on $zmerr"; else bad ok raid "$zp: online"; fi ;; *) k=r && bad crit raid "$zp is $zst" ;; esac
	n="ZFS${sz:+ · $sz}"
	case $zscan in
	*"in progress"*)
		k=y e=run
		[[ $zscan == resilver* ]] && e=resilver
		[[ $zst == ONLINE ]] || k=r
		n+=" · ${zscan%% since*}${zpct:+, $zpct}"
		;;
	*)
		e=idle
		if [[ $zscan == scrub\ repaired* || $zscan == "none requested"* || -z $zscan ]]; then
			scrub_row "$zp" "$zscan" 1
			n+=" · $SC"
			[[ $k == g ]] && k=$SCC
		else n+=" · $zscan"; fi
		;;
	esac
	[[ -n $zerr && $zerr != "No known data errors" ]] && k=r && n+=" · $zerr" && bad crit raid "$zp: $zerr"
	rw_row 2 zfs "$zp" "$zp" "$zst" "$k" "$e" "$n"
	printf '%s' "$zmem"
	zp=""
}
lin_zfs() {
	local l zp="" zst="" zscan="" zerr="" zpct="" zmem="" zmerr="" in=0 a b c d e k
	rc_of zstat
	if [[ $RCN != 0 && -e $TD/zstat.err ]] && ! grep -q "modules are not loaded\|/dev/zfs" "$TD/zstat.err"; then
		rw_row 2 none ZFS "" unknown y "" "zpool gave no answer (exit code $RCN): a pool may hang"
		bad unknown raid "zpool gave no answer (exit code $RCN)"
	fi
	[[ -r $TD/zstat ]] || return 0
	while IFS= read -r l; do
		case $l in
		"  pool: "*)
			zfs_flush
			zp=${l#*: } zst="" zscan="" zerr="" zpct="" zmem="" zmerr="" in=0
			;;
		" state: "*) zst=${l#*: } ;;
		"  scan: "*) zscan=${l#*: } ;;
		*"% done"*) zpct=${l##*, } && [[ $zpct == *% ]] || zpct="${l%\% done*}%" && zpct=${zpct##* } ;;
		"errors: "*) zerr=${l#*: } in=0 ;;
		*NAME*STATE*READ*) in=1 ;;
		$'\t'*)
			((in)) || continue
			read -r a b c d e _ <<<"$l"
			[[ $a == "$zp" || -z $b ]] && continue
			k=g
			case $b in ONLINE | AVAIL) ;; INUSE) k=y ;; *) k=r ;; esac
			[[ $c$d$e =~ [1-9] ]] && zmerr+="${zmerr:+, }$a" && [[ $k == g ]] && k=y
			l=${l#$'\t'}
			zmem+=$(rw_row 2 none "${l%%"$a"*}$a" "" "$b" "$k" "" "member of $zp$([[ $c$d$e =~ [1-9] ]] && printf ' · errors: read %s, write %s, checksum %s' "$c" "$d" "$e")")$'\n'
			;;
		esac
	done <"$TD/zstat"
	zfs_flush
}

lin_btrfs() {
	local i l mp c n st err nd date miss
	for ((i = 0; i < ${#BR[@]}; i++)); do
		mp=${BR[$i]} c=g n="btrfs" st=online err="" nd=0 date="" miss=0
		[[ -r $TD/brshow.$i ]] && while IFS= read -r l; do
			[[ $l == *Label:* ]] && continue # a label may say anything
			case $l in *devid*) nd=$((nd + 1)) ;; esac
			case $l in *[Mm]"issing"* | *MISSING*) miss=1 ;; esac
		done <"$TD/brshow.$i"
		((nd)) && n+=", $nd device$( ((nd > 1)) && printf s)"
		if ((miss)); then
			c=r st=degraded
			bad crit raid "$mp: a btrfs device is missing"
		elif ((nd > 1)); then bad ok raid "$mp: all devices there"; fi
		[[ -r $TD/brstat.$i ]] && while read -r l err; do
			[[ $err =~ ^[1-9][0-9]*$ ]] || continue
			l=${l#\[} l=${l/]./ }
			[[ $c == g ]] && c=y
			n+=" · $l: $err"
			bad warn raid "$mp: $l is $err (btrfs device stats)"
		done <"$TD/brstat.$i"
		l="" err=""
		[[ -r $TD/brscrub.$i ]] && while IFS= read -r l; do
			case $l in
			*[Ss]"crub started"*) date=$l ;;
			*Status:*running*) err=run ;;
			*[Aa]borted* | *[Ii]nterrupted* | *[Cc]anceled*) date="" ;;
			esac
		done <"$TD/brscrub.$i"
		if [[ $err == run ]]; then
			n+=" · scrub running"
			[[ $c == g ]] && c=y
		elif [[ -r $TD/brscrub.$i ]]; then
			scrub_row "$mp" "$date" $((nd > 1))
			n+=" · $SC"
			[[ $c == g ]] && c=$SCC
		else n+=" · needs root for more"; fi
		rw_row 2 btr "$mp" "$mp" "$st" "$c" "${err:-idle}" "$n"
	done
	return 0
}

lin_lvm() {
	local a b c d e f g h k n p free=" " thin=" "
	if [[ ! -s $TD/vgs ]]; then
		if [[ $PRIV == none ]] && have vgs; then rw_row 3 none "Volume groups" "" "needs root" d "" "run it as root, or allow sudo without a password"; fi
		rc_of vgs
		[[ -r $TD/vgs.err && $RCN != 0 ]] && bad unknown lvm "vgs gave no answer (exit code $RCN)"
		return 0
	fi
	rw_grp 3 "VOLUME GROUPS"
	while IFS='|' read -r a b c d e f; do
		a=${a//[[:space:]]/}
		[[ -n $a ]] || continue
		bytes "$b"
		k=$KBH
		bytes "$c"
		[[ $c == 0 ]] && free+="$a " # no room at all
		n=g p=""
		[[ $f == ???p* ]] && n=r p=" · a disk of it is missing" && bad crit lvm "$a: a physical volume is missing"
		rw_row 3 vg "$a" "$a" "$KBH free" "$n" "$c" "of $k · $d disk$([[ $d == 1 ]] || printf s), $e volume$([[ $e == 1 ]] || printf s)$p"
	done <"$TD/vgs"
	rc_of lvs
	[[ $RCN == 0 ]] || bad unknown lvm "lvs gave no answer (exit code $RCN)"
	# LVM names an origin for cached volumes too: only these two are snapshots.
	[[ -r $TD/lvs ]] && while IFS='|' read -r a b _ _ _ _ _ h; do [[ -n $h ]] && thin+="${a//[[:space:]]/}/$b:$h "; done <"$TD/lvs"
	[[ -s $TD/lvs ]] && rw_grp 3 VOLUMES
	[[ -r $TD/lvs ]] && while IFS='|' read -r a b c d e f g h; do
		# vg lv size attr origin data% meta% pool
		a=${a//[[:space:]]/}
		[[ -n $a ]] || continue
		bytes "$c"
		k=lv n=g p="$a"
		[[ $d == V* ]] || h="" # a cached volume names its cache pool there
		if [[ $d == t* ]]; then
			k=pool p+=" · thin pool"
		elif [[ -n $e && $e != \[* ]] && { [[ $d == [sS]* ]] || [[ $d == V* && -n $h && $thin == *" $a/$e:$h "* ]]; }; then
			k=snap p+=" · snapshot of $e"
		elif [[ -n $e ]]; then
			p+=" · on $e"
		fi
		[[ -n $h ]] && p+=" · thin, in $h"
		if [[ $d != ????I* && $f =~ ^([0-9]{1,3})(\.[0-9]+)?$ && ($k == pool || ($k == snap && -z $h)) ]]; then
			f=${BASH_REMATCH[1]}
			p+=" · $f% full${g:+, metadata $g%}"
			[[ $k == pool && $g =~ ^([0-9]{1,3})(\.[0-9]+)?$ ]] && ((BASH_REMATCH[1] > f)) && f=${BASH_REMATCH[1]} # either one stops the pool
			if ((f >= STO_THIN_CRIT)); then
				n=r
				bad crit lvm "$a/$b is $f% full"
			elif ((f >= STO_THIN_WARN)); then
				n=y
				if [[ $k == pool && $free != *" $a "* ]]; then bad warn lvm "$a/$b is $f% full"; elif [[ $k == pool ]]; then bad crit lvm "$a/$b is $f% full and $a has no free space"; else bad warn lvm "the snapshot $a/$b is $f% full; at 100% it is lost"; fi
			else bad ok lvm "$a/$b: $f% full"; fi
		fi
		[[ $d == ????I* ]] && n=r p+=" · invalid: it ran full" && bad warn lvm "the snapshot $a/$b ran full and is useless"
		case ${d:8:1} in
		p | F) n=r p+=" · a disk of it is missing or failed" && bad crit lvm "$a/$b: a disk of it is missing or failed" ;;
		D | M) n=r p+=" · it takes no more writes" && bad crit lvm "$a/$b ran full: it takes no more writes" ;;
		r) n=r p+=" · a disk dropped out: lvchange --refresh" && bad crit lvm "$a/$b needs a refresh: a disk of it dropped out" ;;
		m) [[ $n == g ]] && n=y; p+=" · its copies differ" && bad warn lvm "$a/$b: its copies differ" ;;
		esac
		[[ $d == ?????o* ]] && p+=" · in use"
		rw_row 3 "$k" "$b" "$a/$b" "$KBH" "$n" "$c:$h" "$p"
	done <"$TD/lvs"
	[[ -s $TD/pvs ]] && rw_grp 3 "PHYSICAL VOLUMES"
	[[ -r $TD/pvs ]] && while IFS='|' read -r a b c d; do
		a=${a#"${a%%[![:space:]]*}"}
		[[ -n $a ]] || continue
		bytes "$c"
		k=$KBH
		bytes "$d"
		rw_row 3 none "$a" "" "$k" d "" "${b:-in no group} · $KBH free"
	done <"$TD/pvs"
	return 0
}

spec_dev() { # fstab source -> SD, its device by lsblk ("" = not here)
	local i v=${1#*=} m=$1 l=""
	SD=""
	v=${v//\"/}
	unesc v
	if [[ $1 =~ ^/dev/([^/]+)/([^/]+)$ && ${BASH_REMATCH[1]} != mapper ]]; then m=/dev/mapper/${BASH_REMATCH[1]//-/--}-${BASH_REMATCH[2]//-/--}; fi
	for ((i = 0; i < ${#L_K[@]}; i++)); do
		case $1 in
		UUID=*) [[ ${L_UU[$i]} == "$v" ]] || continue ;;
		LABEL=*) [[ ${L_LBL[$i]} == "$v" ]] || continue ;;
		PARTUUID=*) [[ ${L_PU[$i]} == "$v" ]] || continue ;;
		*) [[ /dev/${L_K[$i]} == "$1" || /dev/mapper/${L_NAME[$i]} == "$m" ]] || continue ;;
		esac
		SD=/dev/${L_K[$i]}
		return 0
	done
	[[ -z $FX ]] || return 1
	case $1 in PARTLABEL=*) l=/dev/disk/by-partlabel/$v ;; /dev/*) l=$1 ;; esac
	[[ -n $l && -e $l ]] && SD=$(readlink -f "$l")
	[[ -n $SD ]]
}

mnt_at() { # mount point -> MI, the index of what is on top there ; 1 = nothing
	local i
	for ((i = ${#M_MP[@]} - 1; i >= 0; i--)); do [[ ${M_MP[$i]} == "$1" ]] && MI=$i && return 0; done
	return 1
}

mnt_real() { # path : mnt_at, also when a link leads there
	local r
	mnt_at "$1" && return 0
	[[ -z $FX ]] && r=$(readlink -f -- "$1" 2>/dev/null) && [[ -n $r && $r != "$1" ]] && mnt_at "$r"
}

ext_sick() { # index into M_* -> SICK, why its writes may fail
	local k=${M_DEV[$1]#/dev/} i
	SICK=""
	[[ ,${M_OP[$1]}, == *,emergency_ro,* ]] && SICK="the kernel stopped all writes after an error"
	[[ ${M_TY[$1]} == ext[234] ]] || return 0
	for ((i = 0; i < ${#L_K[@]}; i++)); do [[ $k == "mapper/${L_NAME[$i]}" ]] && k=${L_K[$i]}; done
	rw_rd "$SR/sys/fs/ext4/$k/errors_count"
	[[ -z $SICK && $V =~ ^[1-9] ]] && SICK="$V errors are recorded in it: it may take no more writes (dmesg); unmount it and run e2fsck"
	return 0
}

is_net() { [[ $1 == nfs || $1 == nfs4 || $1 == cifs || $1 == smb3 || $1 == fuse.sshfs || $1 == fuse.rclone || $1 == davfs || $1 == fuse.glusterfs || $1 == ceph ]]; }

lin_mounts() {
	local i n v c s seen=$'\n' ty
	((${#S_MP[@]})) && rw_grp 4 "/ETC/FSTAB"
	for ((i = 0; i < ${#S_MP[@]}; i++)); do
		ty=${S_TY[$i]}
		[[ $ty == swap ]] && continue # the system tool's
		seen+="${S_MP[$i]}"$'\n'
		mnt_real "${S_MP[$i]}" && seen+="${M_MP[$MI]}"$'\n'
		n="${S_SPEC[$i]} · $ty · ${S_OP[$i]}" c=g v=mounted
		if mnt_real "${S_MP[$i]}"; then
			ext_sick "$MI"
			if [[ -n $SICK ]]; then
				v="ERRORS" c=r n="$SICK · $n"
				bad crit mounts "${S_MP[$i]}: $SICK"
			elif [[ ${M_TY[$MI]} == autofs ]]; then
				v="on demand"
			elif [[ ,${M_OP[$MI]}, == *,ro,* && ,${S_OP[$i]}, != *,ro,* && ! $ty =~ ^(iso9660|squashfs|udf)$ ]]; then
				v="READ-ONLY" c=r n="it should be writable: the kernel switches a disk with errors to read-only (dmesg) · $n"
				bad crit mounts "${S_MP[$i]} became read-only"
			else bad ok mounts "${S_MP[$i]}: mounted"; fi
			used_of "${S_MP[$i]}"
			[[ -n $US ]] && n="$US · $n"
		elif [[ ,${S_OP[$i]}, == *,noauto,* ]]; then
			v="not mounted" c=d
			[[ ,${S_OP[$i]}, == *x-systemd.automount* ]] || n="noauto: only by hand · $n"
		else
			v="not mounted" c=r
			[[ ,${S_OP[$i]}, == *,nofail,* ]] && c=y
			if [[ ${S_SPEC[$i]} == /dev/* || ${S_SPEC[$i]} == *UUID=* || ${S_SPEC[$i]} == LABEL=* ]] && ((${#L_K[@]})) && ! spec_dev "${S_SPEC[$i]}"; then n="its device is not here · $n"; fi
			bad warn mounts "${S_MP[$i]} is in /etc/fstab but not mounted"
		fi
		[[ ${S_SPEC[$i]} =~ ^/dev/(sd|hd|vd|xvd|nvme) ]] && n+=" · named by its device name, which can change: a UUID is safer"
		rw_row 4 fst "${S_MP[$i]}" "${S_MP[$i]}" "$v" "$c" "${S_LN[$i]}" "$n"
	done
	s=0
	for ((i = 0; i < ${#M_MP[@]}; i++)); do
		[[ $seen == *$'\n'"${M_MP[$i]}"$'\n'* ]] && continue
		case ${M_TY[$i]} in overlay | squashfs | autofs | fuse.lxcfs | fuse.gvfsd-fuse | fuse.portal | fusectl | 9p) continue ;; esac
		[[ ${M_DEV[$i]} == /dev/* || ${M_TY[$i]} == zfs || ${M_TY[$i]} == fuse.* ]] || is_net "${M_TY[$i]}" || continue
		case ${M_MP[$i]} in /etc/hosts | /etc/hostname | /etc/resolv.conf | /proc/* | /sys/* | /dev/*) continue ;; esac
		seen+="${M_MP[$i]}"$'\n'
		((s)) || rw_grp 4 "MOUNTED, NOT IN FSTAB"
		s=1
		used_of "${M_MP[$i]}"
		n="${US:+$US · }${M_DEV[$i]} · ${M_TY[$i]}"
		case ${M_TY[$i]} in zfs) n+=" · ZFS mounts it itself" ;; *) n+=" · gone after a restart, unless a service mounts it" ;; esac
		ext_sick "$i"
		if [[ -n $SICK ]]; then
			bad crit mounts "${M_MP[$i]}: $SICK"
			rw_row 4 mnt "${M_MP[$i]}" "${M_MP[$i]}" ERRORS r "${M_DEV[$i]}" "$SICK · $n"
		else rw_row 4 mnt "${M_MP[$i]}" "${M_MP[$i]}" mounted d "${M_DEV[$i]}" "$n"; fi
	done
	return 0
}

lin_shares() {
	local i f l p rest on n=0 v v_ c t
	for ((i = 0; i < ${#M_MP[@]}; i++)); do
		is_net "${M_TY[$i]}" || continue
		((n)) || rw_grp 6 "MOUNTED FROM ELSEWHERE"
		rc_of "net.$n"
		t="${M_DEV[$i]} · ${M_TY[$i]}"
		if [[ -r $TD/net.$n.err ]] && grep -qi stale "$TD/net.$n.err"; then
			v=stale c=r
			bad crit shares "${M_MP[$i]} is stale: ${M_DEV[$i]} has another file system there now"
		elif [[ $RCN == 0 ]]; then
			v=answers c=g
			bad ok shares "${M_MP[$i]}: answers"
		else
			v="no answer" c=r
			bad crit shares "${M_MP[$i]}: ${M_DEV[$i]} does not answer"
		fi
		rw_row 6 net "${M_MP[$i]}" "${M_MP[$i]}" "$v" "$c" "${M_DEV[$i]}" "$t"
		n=$((n + 1))
	done
	t=0
	for f in "$SR/etc/exports" "$SR"/etc/exports.d/*.exports; do
		[[ -r $f ]] || continue
		while read -r p rest || [[ -n $p ]]; do
			[[ $p == /* || $p == \"/* ]] || continue
			((t)) || rw_grp 6 "NFS EXPORTS OF THIS MACHINE"
			t=1 on=0
			[[ -r $SR/var/lib/nfs/etab ]] && while read -r l _; do [[ $l == "$p" ]] && on=1; done <"$SR/var/lib/nfs/etab"
			v=exported c=g l=""
			((on)) || v="not active" c=y l="exportfs -ra, or the NFS server does not run · "
			set -f
			for v_ in $rest; do # "host (rw)", with a blank, is everybody too
				case $v_ in "*("* | "("*) [[ ,${v_#*(} == *,rw[,\)]* ]] && c=y l+="writable for everybody · " && break ;; esac
			done
			set +f
			[[ $rest == *no_root_squash* ]] && l+="root of a client is root here · "
			rw_row 6 none "$p" "$p" "$v" "$c" "" "$l$rest"
		done <"$f"
	done
	return 0
}

# --- I/O rates: /proc/diskstats twice; builtins only, the screen calls it too.
IO_N=() IO_V=() IO_C=() IO_T=()
IP_N=() IP_D=() IP_MS=0
io_clock() { # -> IO_MS
	local a
	IO_MS=0
	read -r a _ 2>/dev/null <"/proc/uptime" || return 1
	IO_MS=$((10#${a%%.*} * 1000 + 10#${a#*.} * 10))
}
io_rates() { # diskstats-file ms : against the last call -> IO_*
	local n r rs rt w ws wt bz i j old k d=$(($2 - IP_MS)) s=""
	local -a nn=() nd=() o=()
	IO_N=() IO_V=() IO_C=() IO_T=()
	[[ -r $1 ]] || return 1
	while read -r _ _ n r _ rs rt w _ ws wt _ bz _; do
		case $n in loop* | ram* | zram* | sr* | fd* | nbd*) continue ;; esac
		[[ -d $SR/sys/block/$n && -n $bz ]] || continue
		[[ $r$w == 00 ]] && continue
		nn+=("$n") nd+=("$r $rs $rt $w $ws $wt $bz")
	done <"$1"
	((d > 0 && IP_MS)) && for ((i = 0; i < ${#nn[@]}; i++)); do
		old=""
		for ((j = 0; j < ${#IP_N[@]}; j++)); do [[ ${IP_N[$j]} == "${nn[$i]}" ]] && old=${IP_D[$j]} && break; done
		[[ -n $old ]] || continue
		read -r -a o <<<"$old"
		read -r r rs rt w ws wt bz <<<"${nd[$i]}"
		r=$((r - o[0])) rs=$((rs - o[1])) rt=$((rt - o[2])) w=$((w - o[3])) ws=$((ws - o[4])) wt=$((wt - o[5])) bz=$((bz - o[6]))
		((r < 0 || w < 0 || bz < 0)) && continue
		k=$((bz * 100 / d))
		((k > 100)) && k=100
		kb_human $((rs * 500 / d))
		s="read $KBH/s ($((r * 1000 / d))/s) · write "
		kb_human $((ws * 500 / d))
		s+="$KBH/s ($((w * 1000 / d))/s)"
		((r + w)) && s+=" · $(((rt + wt) / (r + w))) ms each"
		IO_N+=("${nn[$i]}") IO_V+=("$k% busy") IO_T+=("$s")
		if ((k >= 90)); then IO_C+=(r); elif ((k >= 60)); then IO_C+=(y); else IO_C+=(g); fi
	done
	IP_N=(${nn[@]+"${nn[@]}"}) IP_D=(${nd[@]+"${nd[@]}"}) IP_MS=$2
	return 0
}

save_smart() { # the counters of the SMART rows, for rise_of
	[[ -z $FX || -n ${STO_STATE:-} ]] && mkdir -p "$STATE_DIR" 2>/dev/null || return 0
	{ printf '%s\n' "$SMS" >"$STATE_DIR/smart.$$" && mv -f "$STATE_DIR/smart.$$" "$STATE_DIR/smart"; } 2>/dev/null
	return 0
}

collect_linux() {
	local i d n BAD="" SMAP="" SMS="" SMNO="" old
	local -a BR=() DK=()
	PATH=$PATH:/usr/sbin:/sbin
	[[ -z $FX && ${EUID:-1} != 0 ]] && { if sudo -n true 2>/dev/null; then PRIV=(sudo -n); else PRIV=none; fi; }
	rw_fact root "$([[ $PRIV == none ]] && echo no || echo yes)"
	if [[ -n $FX ]]; then io_rates "$FX/io1" 1000; else io_clock && io_rates /proc/diskstats "$IO_MS"; fi
	cap lsblk lsblk -P -b -o NAME,KNAME,PKNAME,TYPE,SIZE,FSTYPE,LABEL,UUID,MOUNTPOINT,MODEL,SERIAL,ROTA,TRAN,PARTUUID
	have blkid && capr blkid blkid
	cap df sh -c 'df -Pkl 2>/dev/null || df -Pk' # -l: a dead NFS server blocks df
	for d in "$SR"/sys/block/*; do
		n=${d##*/}
		case $n in loop* | ram* | zram* | dm-* | md* | sr* | fd* | nbd* | rbd* | vd* | xvd* | mmcblk* | '*') continue ;; esac
		rw_rd "$d/size"
		[[ $V =~ ^[1-9] && $n =~ ^[a-zA-Z0-9]+$ ]] || continue
		[[ -n $FX || -b /dev/$n ]] || continue
		DK+=("$n")
		# -n standby: a sleeping disk is not woken up.
		have smartctl && capr "smart.$n" smartctl -n standby -i -H -A -l selftest "/dev/$n"
	done
	have vgs && {
		capr vgs vgs --noheadings --separator '|' --units b --nosuffix -o vg_name,vg_size,vg_free,pv_count,lv_count,vg_attr
		capr lvs lvs --noheadings --separator '|' --units b --nosuffix -o vg_name,lv_name,lv_size,lv_attr,origin,data_percent,metadata_percent,pool_lv
		capr pvs pvs --noheadings --separator '|' --units b --nosuffix -o pv_name,vg_name,pv_size,pv_free
	}
	have zpool && {
		cap zlist zpool list -Hp -o name,size,allocated,free,capacity,health,fragmentation
		cap zstat zpool status
	}
	load_mounts
	load_fstab
	n=0 old=" "
	for ((i = 0; i < ${#M_MP[@]}; i++)); do
		if [[ ${M_TY[$i]} == btrfs && $old != *" ${M_DEV[$i]} "* ]]; then # subvolumes: one mount is enough
			old+="${M_DEV[$i]} "
			d=${#BR[@]}
			BR+=("${M_MP[$i]}")
			have btrfs && {
				capr "brshow.$d" btrfs filesystem show "${M_MP[$i]}"
				capr "brstat.$d" btrfs device stats "${M_MP[$i]}"
				capr "brscrub.$d" btrfs scrub status "${M_MP[$i]}"
			}
		elif is_net "${M_TY[$i]}"; then
			[[ -n $FX ]] || ut_cap "$TD" "net.$n" 5 stat -f "${M_MP[$i]}"
			n=$((n + 1))
		fi
	done
	wait
	load_blk
	load_df
	[[ -r $STATE_DIR/smart ]] && SMS=$(cat "$STATE_DIR/smart")
	old=$SMS
	for d in ${DK[@]+"${DK[@]}"}; do smart_of "$d"; done
	[[ -n $SMNO ]] && bad na smart "$SMNO"
	[[ $SMS == "$old" ]] || save_smart
	lin_devices
	lin_md
	lin_zfs
	lin_btrfs
	lin_lvm
	lin_mounts
	lin_shares
	if [[ -n $FX ]]; then io_rates "$FX/io2" 2000; else
		sleep 1
		io_clock && io_rates /proc/diskstats "$IO_MS"
	fi
	for ((i = 0; i < ${#IO_N[@]}; i++)); do rw_row 5 io "${IO_N[$i]}" "" "${IO_V[$i]}" "${IO_C[$i]}" "" "${IO_T[$i]}"; done
	rw_fact bad "$BAD"
}

collect_macos() {
	local l k v id="" node="" nm="" mp="" sz="" smart="" ssd="" whole="" ty="" virt="" BAD="" n c
	cap info diskutil info -all
	cap df df -Pkl
	cap exports cat /etc/exports
	cap mounts mount
	wait
	load_df
	[[ -r $TD/info ]] && while IFS= read -r l || [[ -n $l ]]; do
		k=${l%%:*} v=${l#*:}
		k=${k#"${k%%[![:space:]]*}"} v=${v#"${v%%[![:space:]]*}"}
		case $k in
		"Device Identifier") id=$v ;;
		"Device Node") node=$v ;;
		"Part of Whole") whole=$v ;;
		"Device / Media Name") nm=$v ;;
		"Volume Name") [[ $v == "Not applicable"* ]] || nm=${v:-$nm} ;;
		"Mount Point") mp=$v ;;
		"Type (Bundle)" | "Partition Type") ty=${ty:-$v} ;;
		"Disk Size" | "Total Size") [[ $v =~ \(([0-9]+)\ Bytes ]] && sz=${BASH_REMATCH[1]} ;;
		"SMART Status") smart=$v ;;
		"Solid State") ssd=$v ;;
		Virtual) virt=$v ;;
		"****"*)
			if [[ -n $id ]]; then
				bytes "$sz"
				c=d n="${ty:+$ty · }$nm"
				[[ $ssd == Yes ]] && n+=" · SSD"
				if [[ -n $mp ]]; then
					used_of "$mp"
					n+=" · on $mp${US:+, $US}"
				fi
				if [[ $id == "$whole" && $virt != Yes ]]; then
					case $smart in
					Verified) c=g && bad ok smart "$id: verified" ;;
					*[Ff]ail*) c=r && bad crit smart "$id: SMART says $smart" ;;
					esac
					rw_row 1 smart "$id · $nm" "$node" "${smart:-unknown}" "$c" "" "macOS tells only the verdict; smartmontools shows the counters"
					n+=" · SMART $smart"
				fi
				rw_row 0 "$([[ $id == "$whole" ]] && echo disk || echo part)" "$([[ $id == "$whole" ]] || printf '  ')$id" "$node" "$KBH" "$c" "" "$n"
			fi
			id="" node="" nm="" mp="" sz="" smart="" ssd="" whole="" ty="" virt=""
			;;
		esac
	done < <(cat "$TD/info" && printf '\n**********\n')
	[[ -r $TD/mounts ]] && while IFS= read -r l; do # DEVICE on /POINT (type, options)
		[[ $l == *" on /"*" ("*")" ]] || continue
		k=${l%%" on /"*} v=/${l#*" on /"}
		n=${v##*" ("} v=${v%" ("*}
		case $n in devfs* | autofs*) continue ;; esac
		used_of "$v"
		rw_row 4 none "$v" "$v" mounted d "" "${US:+$US · }$k · ${n%)}"
		case $n in nfs* | smbfs* | afpfs* | webdav*) rw_row 6 none "$v" "$v" mounted d "" "$k · ${n%%,*}" ;; esac
	done <"$TD/mounts"
	[[ -r $TD/exports ]] && while read -r l; do [[ $l == /* ]] && rw_row 6 none "${l%%[[:space:]]*}" "" "in /etc/exports" d "" "${l#*[[:space:]]}"; done <"$TD/exports"
	rw_fact bad "$BAD"
}

# One PowerShell start for everything, fed on stdin, one statement per line (5.1).
# The reliability counters (hours, wear, temperature) need an administrator.
IFS= read -r -d "" STO_PS <<'PS' || true
$ErrorActionPreference='SilentlyContinue'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
Get-PhysicalDisk|ForEach-Object{$r=$_|Get-StorageReliabilityCounter;'pd='+$_.DeviceId+'|'+$_.FriendlyName+'|'+$_.Size+'|'+$_.MediaType+'|'+$_.BusType+'|'+$_.HealthStatus+'|'+$r.Temperature+'|'+$r.Wear+'|'+$r.PowerOnHours+'|'+$r.ReadErrorsUncorrected}
Get-Partition|ForEach-Object{'part='+$_.DiskNumber+'|'+$_.PartitionNumber+'|'+[string]$_.DriveLetter+'|'+$_.Size+'|'+$_.Type}
Get-Volume|ForEach-Object{'vol='+[string]$_.DriveLetter+'|'+$_.FileSystemLabel+'|'+$_.FileSystemType+'|'+$_.HealthStatus+'|'+$_.Size+'|'+$_.SizeRemaining+'|'+$_.DriveType}
Get-StoragePool -IsPrimordial $false|ForEach-Object{'pool='+$_.FriendlyName+'|'+$_.HealthStatus+'|'+$_.OperationalStatus+'|'+$_.Size+'|'+$_.AllocatedSize}
Get-VirtualDisk|ForEach-Object{'vd='+$_.FriendlyName+'|'+$_.ResiliencySettingName+'|'+$_.HealthStatus+'|'+$_.OperationalStatus+'|'+$_.Size}
Get-SmbShare|ForEach-Object{'share='+$_.Name+'|'+$_.Path+'|'+$_.Description}
Get-SmbMapping|ForEach-Object{'map='+$_.LocalPath+'|'+$_.RemotePath+'|'+$_.Status}
Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk|ForEach-Object{'io='+$_.Name+'|'+$_.PercentIdleTime+'|'+$_.DiskReadBytesPersec+'|'+$_.DiskWriteBytesPersec+'|'+$_.DiskReadsPersec+'|'+$_.DiskWritesPersec}
'end=1'
PS
sto_ps() { printf '%s\n' "$STO_PS" | nt_nopc powershell.exe -NoProfile -NonInteractive -Command -; }

collect_windows() {
	local l k v a b c d e f g h i j n last="" end=0 BAD="" vols="" cd admin=0
	TMO=$((TMO * 3)) cap ps sto_ps
	wait
	[[ -r $TD/ps ]] || return 0
	while IFS= read -r l; do # the volumes first: partitions name them
		l=${l%$'\r'}
		[[ $l == vol=* ]] && vols+="$l"$'\n'
	done <"$TD/ps"
	while IFS= read -r l; do
		l=${l%$'\r'}
		k=${l%%=*} v=${l#*=}
		IFS='|' read -r a b c d e f g h i j <<<"$v"
		case $k in
		pd)
			bytes "$c"
			n="$b · $d · $e" cd=g
			case $f in
			Healthy) bad ok smart "$b: healthy" ;;
			Warning) cd=y && bad warn smart "$b: Windows reports a warning" ;;
			*) cd=r && bad crit smart "$b: $f" ;;
			esac
			rw_row 0 disk "Disk $a" "$a" "$KBH" "$cd" "" "$n · $f"
			while IFS= read -r l; do
				[[ $l == "part=$a|"* ]] || continue
				IFS='|' read -r _ e _ f g <<<"${l%$'\r'}"
				bytes "$f"
				n=$g
				f=${l#part=*|*|} f=${f%%|*}
				if [[ $f == [A-Z] && $vols == *"vol=$f|"* ]]; then
					l=${vols#*"vol=$f|"}
					l=${l%%$'\n'*}
					n+=" · $f: ${l%%|*} · $(printf '%s' "$l" | cut -d'|' -f2)"
				fi
				rw_row 0 part "  Partition $e" "" "$KBH" d "" "$n"
			done <"$TD/ps"
			IFS='|' read -r a b c d e f g h i j <<<"$v"
			rw_grp 1 "Disk $a · $b"
			rw_row 1 smart Health "$a" "$f" "$cd" "" "what Windows makes of the disk's own report"
			[[ $g$h$i =~ [1-9] ]] && admin=1
			[[ $g =~ ^[1-9][0-9]*$ ]] && rw_row 1 smart Temperature "$a" "$g °C" "$( ((g >= 70)) && echo y || echo d)"
			[[ $h =~ ^[0-9]+$ && $admin == 1 ]] && rw_row 1 smart Wear "$a" "$h%" "$( ((h >= 80)) && echo y || echo g)" "" "of the writes the maker promises"
			[[ $i =~ ^[1-9][0-9]*$ ]] && rw_row 1 smart "Power-on time" "$a" "$i h" d "" "$((i / 8760))y $((i % 8760 / 24))d"
			[[ $j =~ ^[1-9][0-9]*$ ]] && rw_row 1 smart "Read errors" "$a" "$j" y "" "not corrected" && bad warn smart "$b: $j read errors"
			((admin)) || rw_row 1 none Counters "" "needs an administrator" d "" "temperature, wear and hours"
			;;
		pool)
			bytes "$d"
			l=$KBH
			bytes "$e"
			cd=g
			if [[ $b == Healthy ]]; then bad ok raid "$a: healthy"; else cd=r && bad crit raid "the pool $a is $b ($c)"; fi
			rw_row 2 none "$a" "$a" "$b" "$cd" "" "Storage Spaces pool · $c · $KBH of $l used"
			;;
		vd)
			bytes "$e"
			cd=g
			if [[ $c == Healthy ]]; then bad ok raid "$a: healthy"; else cd=r && bad crit raid "the virtual disk $a is $c ($d)"; fi
			rw_row 2 none "$a" "$a" "$c" "$cd" "" "virtual disk · $b · $d · $KBH"
			;;
		vol)
			[[ $e =~ ^[1-9][0-9]*$ ]] || continue
			bytes "$e"
			l=$KBH cd=g
			[[ $f =~ ^[0-9]+$ ]] && n=$(((e - f) * 100 / e)) || n=0
			[[ $d == Healthy ]] || { cd=y && bad warn mounts "${a:-$b}: Windows says $d"; }
			rw_row 4 none "${a:+$a:}${a:+ }${b:-${a:+volume}}" "$a" "$d" "$cd" "" "$n% of $l used · $c · $g"
			;;
		share | map)
			[[ $k == "$last" ]] || rw_grp 6 "$([[ $k == share ]] && echo "SHARES OF THIS MACHINE" || echo "MAPPED FROM ELSEWHERE")"
			last=$k
			if [[ $k == share ]]; then
				rw_row 6 none "$a" "$a" shared "$([[ $a == *\$ ]] && echo d || echo g)" "" "$b${c:+ · $c}"
			else
				cd=g
				[[ $c == OK || $c == 0 ]] || { cd=y && bad warn shares "${a:-$b} is $c"; }
				rw_row 6 none "${a:-$b}" "$a" "$c" "$cd" "" "$b"
			fi
			;;
		io)
			[[ $a != _Total && $b =~ ^[0-9]+$ ]] || continue
			n=$((100 - (b > 100 ? 100 : b)))
			kb_human $((${c:-0} / 1024))
			l="read $KBH/s (${e:-0}/s) · write "
			kb_human $((${d:-0} / 1024))
			rw_row 5 none "Disk $a" "" "$n% busy" "$( ((n >= 90)) && echo r || echo g)" "" "$l$KBH/s (${f:-0}/s)"
			;;
		end) end=1 ;;
		esac
	done <"$TD/ps"
	((end)) || bad unknown - "PowerShell gave no full answer in time (STO_TMO)"
	rw_fact bad "$BAD"
}

scan_job() { # -> scan lines on stdout
	if [[ -n $FX ]]; then TD=$FX; else
		TD=$(mktemp -d "${TMPDIR:-/tmp}/storage.XXXXXX") || return 1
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
	return 0 # the trap removes $TD
}

scan_apply() { rw_apply; } # stdin: scan_job output

start_scan() { # [toast when finished]
	SCAN_MSG=${1:-}
	JOB=scan
	BUSY_MSG="reading disks and mounts…"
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

IO_LAST=0
sheet_idle() { # IO: new rates every 2 s, without a fork
	local i j
	((SHEET == 5 && LOADED)) && [[ $OSK == linux && -z $FX ]] || return 1
	((HELP || SETTINGS || SEARCHING || SECONDS - IO_LAST < 2)) && return 1
	IO_LAST=$SECONDS
	io_clock && io_rates /proc/diskstats "$IO_MS" || return 1
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == io ]] || continue
		for ((j = 0; j < ${#IO_N[@]}; j++)); do
			[[ ${IO_N[$j]} == "${Y_KEY[$i]}" ]] || continue
			Y_VAL[i]=${IO_V[$j]} Y_CODE[i]=${IO_C[$j]} Y_NOTE[i]=${IO_T[$j]}
		done
	done
	build_list
}

# --- Rows ---------------------------------------------------------------------
sheet_columns() { COLH=(WHAT STATE "" NOTE:60); }
row_cols() { ROWC=("${Y_NOTE[$1]}"); } # item index -> ROWC
build_list() { rw_list; }

prim_label() {
	PRIM=raw
	sel_gi || return 0
	case ${Y_KIND[$GI]} in
	fst | mnt) if [[ ${Y_VAL[$GI]} == "not mounted" ]]; then PRIM=mount; else PRIM=unmount; fi ;;
	md | zfs | btr) case ${Y_X[$GI]} in idle) PRIM=check ;; check | run) PRIM="stop the check" ;; esac ;;
	lv) PRIM=extend ;;
	esac
}

build_details() { # [visible rows]
	local i
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		if ((! LOADED)); then
			det_head reading
			dl_wrap "$DI" "reading disks and mounts…"
		elif [[ -n $QUERY ]]; then
			det_head "no match"
			dl_wrap "$TX" "Nothing matches “${QUERY}”. Esc clears the search."
		else
			det_head "nothing here"
			empty_msg
			dl_wrap "$TX" "$EMSG"
		fi
		return
	fi
	i=$GI
	det_head "${Y_KEY[$i]#"${Y_KEY[$i]%%[! ]*}"}"
	det_state "${Y_CODE[$i]}" "${Y_VAL[$i]:-unknown}"
	((${#Y_VAL[$i]} > DET_W - 4)) && det_long value "${Y_VAL[$i]}"
	[[ -n ${Y_NOTE[$i]} ]] && dl_wrap "$TX" "${Y_NOTE[$i]}"
	[[ ${Y_KIND[$i]} == fst ]] && det_long line "${Y_X[$i]}"
	cta_mark
	prim_label
	dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" "$PRIM"
	case $SHEET in
	0) dl_keys "x|grow a partition into free space" "T|self-test of a disk" "v|raw" ;;
	1) dl_keys "T|start a self-test" "v|the full SMART report" ;;
	2) dl_keys "R|check / scrub, or stop it" "v|raw" ;;
	3) dl_keys "x|extend" "i|new volume or snapshot" "d|remove a snapshot" "v|raw" ;;
	4) dl_keys "t|mount / unmount" "e|edit the line" "i|new line" "d|remove the line" "c|trim an SSD" "T|test fstab" "U|restore fstab" "O|open disk" ;;
	6) dl_keys "i|NFS mount" "t|mount / unmount" "v|raw" ;;
	*) dl_keys "v|raw output" ;;
	esac
	det_trim "${1:-0}"
}

sheet_keys() {
	case $SHEET in
	0) KK=("x|grow" "T|self-test" "v|raw") ;;
	1) KK=("T|self-test" "v|report") ;;
	2) KK=("R|check" "v|raw") ;;
	3) KK=("x|extend" "i|new" "d|remove snapshot" "v|raw") ;;
	4) KK=("t|mount" "e|edit" "i|new" "d|remove" "c|trim" "T|test" "U|backups") ;;
	5) KK=("v|raw") ;;
	6) KK=("t|mount" "i|NFS mount" "v|raw") ;;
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
	elif [[ -n $F_bad ]]; then
		H2P=${F_bad#* } c=$YE
		[[ $F_bad == crit* ]] && c=$RE
	elif [[ $F_root == no ]]; then
		H2P="SMART and LVM need root"
	else H2P="no problem found"; fi
	((${#H2P} > $1 / 2)) && H2P="${H2P:0:$(($1 / 2 - 1))}…"
	H2="$c$H2P$R"
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((! LOADED)); then
		EMSG="reading…"
	else
		case $SHEET in
		2) EMSG="no RAID array, ZFS pool or btrfs here" ;;
		3) EMSG="no LVM volume group here" ;;
		6) EMSG="no network share is mounted or exported" ;;
		*) EMSG="nothing here" ;;
		esac
	fi
}

jump_to() { # item index -> JT : what fills a mounted volume is the disk tool's business
	JT=""
	case ${Y_KIND[$1]} in fst | mnt | net) [[ ${Y_VAL[$1]} == "not mounted" ]] || JT=disk ;; esac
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
		"${A}mounts${R}         ${B}t${R} mount / unmount ${DI}·${R} ${B}i${R} new line ${DI}·${R} ${B}e${R} edit"
		"${A}remove${R}         ${B}d${R} an fstab line, a snapshot"
		"${A}volumes${R}        ${B}x${R} extend ${DI}·${R} ${B}i${R} new volume or snapshot"
		"${A}care${R}           ${B}R${R} scrub / RAID check ${DI}·${R} ${B}c${R} trim"
		"${A}test${R}           ${B}T${R} disk self-test, fstab"
		"${A}look${R}           ${B}v${R} raw output"
		"${A}undo${R}           ${B}U${R} restore a backup of fstab"
		"${A}space${R}          ${B}O${R} open the disk tool"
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

# --- Actions --------------------------------------------------------------------
# No partitioning, no mkfs, no pvremove / vgremove, no array member removed: one
# wrong letter there is a lost disk. Those stay in the shell.
need_linux() { # what : 0 when it can change something here
	action_busy && return 1
	if [[ -n $FX ]]; then
		toast "saved output is shown: nothing to change" "$YE"
	elif [[ $OSK != linux ]]; then
		toast "$1: only on Linux" "$YE"
	else return 0; fi
	cli_done 1
	return 1
}

PROTECT=" / /usr /etc /var /boot /boot/efi /home "
mp_of() { # path -> MPO, the mount point it is on
	local i
	MPO=/
	for ((i = 0; i < ${#M_MP[@]}; i++)); do
		[[ $1/ == "${M_MP[$i]%/}"/* && ${#M_MP[$i]} -gt ${#MPO} ]] && MPO=${M_MP[$i]}
	done
}
critical() { # mount point : 0 when a mistake there can stop a start, or this tool
	local p=$1 r
	slashes p
	r=$(readlink -f -- "$p" 2>/dev/null) || r=$p
	[[ $PROTECT == *" $p "* || $PROTECT == *" ${r:-$p} "* ]] && return 0
	((${#M_MP[@]})) || load_mounts
	mp_of "$(cd -- "$SCRIPT_DIR" && pwd -P)"
	[[ $MPO == "$p" || $MPO == "$r" ]]
}
# Mounting there would hide the programs and settings the system runs on.
mp_free() { # mount point : 1 = a system folder (said in SW)
	local p=$1 r
	slashes p
	r=$(readlink -f -- "$p" 2>/dev/null) || r=$p
	for p in "$p" "$r"; do
		case $p in
		/ | /bin | /bin/* | /sbin | /sbin/* | /lib* | /usr | /usr/* | /etc | /etc/* | /dev | /dev/* | /proc | /proc/* | /sys | /sys/* | /run | /run/* | /root)
			SW="$p belongs to the system: a mount there would hide it"
			return 1
			;;
		esac
	done
	return 0
}

mp_ok() { [[ $1 =~ ^/[A-Za-z0-9_./@:+-]*[A-Za-z0-9_@:+-]$ && $1 != *..* && $1 != *//* ]]; }
opt_ok() { [[ $1 =~ ^[A-Za-z0-9_=.,:/@%+-]+$ ]]; }
f_line() {
	mp_ok "$mp" || {
		form_bad mp "a full path; letters, digits and . _ - @ : + only"
		return 1
	}
	if [[ $mp != "${omp:-}" ]] && ! mp_free "$mp"; then
		form_bad mp "$SW"
		return 1
	fi
	if [[ $how == compressed && $fs != btrfs ]]; then
		form_bad how "only btrfs compresses, this is $fs"
		return 1
	fi
	opt_ok "$opts" && return 0
	form_bad own "options with commas, no blanks"
	return 1
}

# The options field of the fstab forms: a choice of usual sets, or typed ones.
# The caller has the locals fs how own base opts, and fss = "|device type…" or "".
fs_net() { [[ $1 =~ ^(nfs4?|cifs|smb3|smbfs)$ ]]; }
opt_base() { # type -> base, for a new line
	base=defaults,nofail
	if fs_net "$1"; then base=defaults,_netdev,nofail; fi
	# These keep no owners: without uid everything in them belongs to root.
	[[ $1 =~ ^(vfat|exfat|ntfs.*)$ ]] && base+=",${OPT_UID:+uid=$OPT_UID,}umask=022"
	return 0
}
opt_add() { # options more -> OPT, both without what contradicts "more"
	local o m g out
	local -a a_ b_
	OPT=$1
	IFS=, read -r -a b_ <<<"$2"
	for m in ${b_[@]+"${b_[@]}"}; do
		out=""
		IFS=, read -r -a a_ <<<"$OPT"
		for o in ${a_[@]+"${a_[@]}"}; do
			[[ $o == "$m" || $m == *=* && ${o%%=*} == "${m%%=*}" ]] && continue
			for g in "|ro|rw|" "|noatime|atime|relatime|strictatime|" "|nosuid|suid|" "|nodev|dev|" "|noexec|exec|" "|nofail|fail|"; do
				[[ $g == *"|$m|"* && $g == *"|$o|"* ]] && continue 2
			done
			out+="${out:+,}$o"
		done
		OPT="${out:+$out,}$m"
	done
}
opt_field() { # type(s) new|edit : adds the two fields
	local l="no access times|read-only|no programs"
	if [[ $2 == new ]]; then l="usual|$l"; elif fs_net "$1"; then l="as it is|wait for the network|$l"; else l="as it is|start without it|$l"; fi
	fs_net "$1" || [[ ! -d /run/systemd/system ]] || l+="|can be unplugged"
	[[ $1 == *btrfs* ]] && l+="|compressed"
	form_add how "options" pick "" "the line below shows what will be written" "$l|type them"
	form_add own "type them" text "$base" "with commas and no blanks, e.g. noatime, ro, nofail"
}
opt_live() { # the choice -> opts, and what it means
	local w=""
	if [[ -n ${fss:-} ]]; then
		fs=${fss#*"|${pick%% *} "} fs=${fs%%|*}
		opt_base "$fs"
	fi
	FORM_NOTES=() OPT=""
	case $how in
	"no access times") w="reading a file no longer writes a time to the disk" OPT=noatime ;;
	read-only) w="nobody can change anything in it" OPT=ro ;;
	"no programs") w="for data: no program in it runs, no device file in it works" OPT=nosuid,nodev,noexec ;;
	"can be unplugged") w="the start waits 10 seconds for it, not 90" OPT=nofail,noatime,x-systemd.device-timeout=10s ;;
	compressed) w="btrfs compresses what is written from now on" OPT=compress=zstd ;;
	"wait for the network") w="mounted after the network is up; the machine starts without the server too" OPT=_netdev,nofail ;;
	"start without it") w="the machine starts even when the disk is gone" OPT=nofail ;;
	usual) if fs_net "$fs"; then w="it waits for the network, and the machine starts without the server"; else w="the machine starts even when the disk is gone"; fi ;;
	esac
	opt_add "$base" "$OPT"
	opts=$OPT
	form_off own 1
	[[ $how == "type them" ]] && opts=$own && form_off own 0
	form_note "$opts${w:+: $w.}"
	form_note "$note"
}
OPT_UID=""
opt_uid() { # the account that would own the files of a FAT, exFAT or NTFS disk
	OPT_UID=${SUDO_UID:-$(id -u 2>/dev/null)}
	[[ $OPT_UID =~ ^[1-9][0-9]*$ ]] || OPT_UID=""
}

fstab_errs() { # file -> FE, errors in it; FET, the text
	local l n=0
	FE=0 FET=""
	while IFS= read -r l || [[ -n $l ]]; do # what no fstab can have
		read -r -a a_ <<<"$l"
		((${#a_[@]})) && [[ ${a_[0]} != \#* ]] || continue
		if ((${#a_[@]} < 3 || ${#a_[@]} > 6)) || [[ ${a_[1]} != /* && ${a_[1]} != none && ${a_[1]} != swap ]]; then
			FE=$((FE + 1)) FET+="  not a mount line: $l"$'\n'
		fi
	done <"$1"
	findmnt --help 2>/dev/null | grep -q -- --verify || return 0
	while IFS= read -r l; do
		case $l in
		*"unreachable on boot required target"*) ;; # the folder is made below
		*"[E]"* | *"parse error at"*) n=$((n + 1)) FET+="$l"$'\n' ;;
		esac
	done < <(LC_ALL=C findmnt --verify --tab-file "$1" 2>&1)
	FE=$((FE + n))
}

put_fstab() { # new-content mount-point question : test, show, ask, write ; 1 = not written
	local old a="" t=$TMPF
	wf_get /etc/fstab && wf_new < <(printf '%s' "$WF_OLD") || {
		TMPF=$t
		term_close "/etc/fstab was not written" "$RE"
		return 1
	}
	fstab_errs "$TMPF"
	rm -f -- "$TMPF"
	TMPF=$t
	old=$FE
	fstab_errs "$1"
	wf_diff /etc/fstab "$1"
	if ((FE > old)); then
		printf '%s%s%s\n' "$RE" "$FET" "$R"
		cli_done 1
		term_close "that /etc/fstab has an error: nothing written" "$RE"
		return 1
	fi
	if critical "$2"; then
		printf '  %s%s is needed for the start, or for this toolbox. A wrong line can stop the next start.%s\n\n' "$YE" "$2" "$R"
		ask_name a "  Type $2 to go on: " "$2"
		if [[ $a != "$2" ]]; then
			cli_done 1
			term_close "unchanged"
			return 1
		fi
	elif ! confirm_yes "  $3 [y/N] "; then
		term_close "unchanged"
		return 1
	fi
	if ! wf_put "$1" /etc/fstab; then
		term_close "/etc/fstab was not written" "$RE"
		return 1
	fi
	fstab_reload
	return 0
}
fstab_reload() { # systemd makes its mount units from the file
	[[ -d /run/systemd/system ]] && run_shown as_root systemctl daemon-reload
	return 0
}

fstab_new() { # spec mp type opts what : write the line, mount it; a line that fails is taken out
	local pass=0 mp=$2 old="" ok=1
	[[ $3 == ext[234] ]] && pass=2
	wf_get /etc/fstab && wf_new < <(
		printf '%s' "${WF_OLD:+${WF_OLD%$'\n'}$'\n'}"
		printf '%s %s %s %s 0 %s\n' "$1" "$mp" "$3" "$4" "$pass"
	) || {
		term_close "nothing written" "$RE"
		return
	}
	# The way back is a copy of its own: the backup folder may be full or gone by then.
	local new=$TMPF
	if [[ -e /etc/fstab ]]; then
		wf_new < <(printf '%s' "$WF_OLD") || {
			rm -f -- "$new"
			term_close "nothing written" "$RE"
			return
		}
		old=$TMPF
	fi
	[[ -d $mp && -n $(ls -A "$mp" 2>/dev/null) ]] && printf '  %s%s is not empty: what is in it is hidden while this is mounted.%s\n' "$YE" "$mp" "$R"
	if ! put_fstab "$new" "$mp" "Write it and mount $mp?"; then
		rm -f -- "$new" ${old:+"$old"}
		return
	fi
	[[ -d $mp ]] || run_shown as_root mkdir -p "$mp"
	if [[ ,$4, == *,noauto,* ]]; then
		term_close "written; $mp is mounted by hand (noauto)" "$GR"
	elif run_shown as_root mount "$mp" && mounted_is "$5" "$mp"; then
		term_close "$5 is on $mp, now and after every start" "$GR"
	else
		printf '\n  %s, so the line is taken out again.\n' "$([[ $RC == 0 ]] && printf 'Something else was mounted there' || printf 'It does not mount')"
		[[ $RC == 0 ]] && run_shown as_root umount "$mp"
		if [[ -n $old ]]; then wf_set "$old" /etc/fstab || ok=0; else wf_rm /etc/fstab || ok=0; fi
		fstab_reload
		cli_done 1
		if ((ok)); then term_close "$mp could not be mounted: /etc/fstab is as before" "$RE"; else term_close "$mp could not be mounted and ITS LINE IS STILL IN /etc/fstab: take it out before a restart" "$RE"; fi
	fi
	rm -f -- "$new" ${old:+"$old"}
}
mounted_is() { # device mount-point : 0 unless another device landed there
	[[ $1 == /dev/* && $GATE == "" ]] || return 0
	load_mounts
	mnt_real "$2" || return 0
	[[ ${M_TY[$MI]} == btrfs || ${M_DEV[$MI]} != /dev/* || $(readlink -f "${M_DEV[$MI]}") == "$(readlink -f "$1")" ]]
}

dev_facts() { # device -> DF_FS DF_UU ; 1 = not a block device
	local l
	DF_FS="" DF_UU=""
	[[ $1 =~ ^/dev/[A-Za-z0-9_./+-]+$ && -b $1 ]] || return 1
	l=$(as_root lsblk -d -n -P -o FSTYPE,UUID "$1" 2>/dev/null)
	lb "$l" FSTYPE
	if [[ -z $V ]]; then # no udev: ask the device itself
		l=$(as_root blkid "$1" 2>/dev/null)
		l=${l#*: }
		lb "$l" TYPE
	fi
	DF_FS=$V
	lb "$l" UUID
	DF_UU=$V
	return 0
}
fs_mounts() { [[ -n $1 && ! $1 =~ ^(swap|crypto_LUKS|LVM2_member|linux_raid_member|zfs_member|squashfs)$ ]]; }

do_fstab_add() { # [device mountpoint [options]]
	local dev=${1:-} mp=${2:-} opts=${3:-defaults,nofail} i list="" pick="" fs="" fss="" how="" own="" base="" note
	local re=' · (ext[234]|xfs|btrfs|vfat|ntfs[^ ]*|exfat)( |$)'
	need_linux "fstab lines" || return
	if [[ -n $dev ]]; then
		if ! mp_ok "$mp" || ! opt_ok "$opts"; then
			cli_bad "the mount point is a full path, the options have commas and no blanks"
			return
		fi
		mp_free "$mp" || {
			cli_bad "$SW"
			return
		}
	else
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			[[ ${Y_SH[$i]} == 0 && ${Y_NOTE[$i]} == *"not mounted"* ]] || continue
			list+="${list:+|}${Y_ARG[$i]} ${Y_VAL[$i]}"
			[[ ${Y_NOTE[$i]} =~ $re ]] && fs=${BASH_REMATCH[1]} || fs=""
			fss+="|${Y_ARG[$i]} $fs"
		done
		if [[ -z $list ]]; then
			toast "no file system is waiting to be mounted (a new disk needs mkfs first, in the shell)" "$YE"
			return
		fi
		term_open "New line in /etc/fstab"
		form_new
		form_add pick "device" pick "" "a file system that is not mounted" "$list"
		form_add mp "mount on" text "/mnt/data" "the folder is made when it is missing"
		base=$opts note="The line names the file system by its UUID, which stays when disks change places."
		opt_uid
		opt_field "$fss" new
		form_run Next f_line opt_live || {
			term_close "unchanged"
			return
		}
		dev=${pick%% *}
	fi
	((CLI_ON)) && term_open "New line in /etc/fstab"
	load_fstab
	for ((i = 0; i < ${#S_MP[@]}; i++)); do
		[[ ${S_MP[$i]} == "$mp" ]] || continue
		cli_done 1
		term_close "$mp has a line in /etc/fstab already" "$YE"
		return
	done
	load_mounts
	if mnt_real "$mp"; then
		cli_done 1
		term_close "something is mounted on $mp already" "$YE"
		return
	fi
	if ! dev_facts "$dev"; then
		cli_done 1
		term_close "$dev is not a block device here" "$RE"
		return
	fi
	if ! fs_mounts "$DF_FS"; then
		cli_done 1
		term_close "$dev has ${DF_FS:-no file system}: nothing to mount" "$RE"
		return
	fi
	pick="${DF_UU:+UUID=}${DF_UU:-$dev}"
	# A snapshot or a dd copy has the same UUID: the line would take either.
	if [[ -n $DF_UU && $DF_FS != btrfs ]] && (($({ as_root blkid -c /dev/null 2>/dev/null || as_root blkid; } | grep -c " UUID=\"$DF_UU\"") > 1)); then
		pick=$(readlink -f "$dev")
		rw_rd "/sys/class/block/${pick##*/}/dm/name"
		[[ $pick == /dev/mapper/* ]] && V=${pick##*/} # no udev: the name is the node
		if [[ -z $V ]]; then
			cli_done 1
			term_close "another device has the same UUID (a copy or snapshot): the line could mount the wrong one" "$RE"
			return
		fi
		pick=/dev/mapper/$V
		printf '  %sAnother device has the same UUID, so the line names %s.%s\n' "$YE" "$pick" "$R"
	fi
	fstab_new "$pick" "$mp" "$DF_FS" "$opts" "$dev"
}

f_nfs() {
	[[ $src =~ ^[A-Za-z0-9._-]+:/[A-Za-z0-9_./-]*$ ]] || {
		form_bad src "server:/folder"
		return 1
	}
	f_line
}
do_nfs() { # i on SHARES
	local src="" mp="" opts="" fs=nfs how="" own="" base note="NFS has the rights of the server: numbers of users and groups must fit on both sides."
	need_linux "NFS mounts" || return
	if ! command -v mount.nfs >/dev/null 2>&1 && [[ ! -x /sbin/mount.nfs && ! -x /usr/sbin/mount.nfs ]]; then
		toast "no NFS client here: install nfs-common (Debian) or nfs-utils" "$YE"
		return
	fi
	term_open "Mount an NFS share"
	form_new
	form_add src "from" text "" "server:/folder"
	form_add mp "mount on" text "/mnt/nfs" "the folder is made when it is missing"
	opt_base nfs
	opt_field nfs new
	form_run Next f_nfs opt_live || {
		term_close "unchanged"
		return
	}
	load_mounts
	load_fstab
	if mnt_real "$mp" || [[ $'\n'$(printf '%s\n' ${S_MP[@]+"${S_MP[@]}"})$'\n' == *$'\n'"$mp"$'\n'* ]]; then
		term_close "$mp is in use already" "$YE"
		return
	fi
	fstab_new "$src" "$mp" nfs "$opts" "$src"
}

fstab_without() { # index into S_* new-line : the file with that line replaced ("" = without) -> TMPF ; 1 = not found
	local l hit=0
	wf_get /etc/fstab && wf_new < <(while IFS= read -r l || [[ -n $l ]]; do
		read -r -a a_ <<<"$l"
		if ((! hit)) && [[ ${a_[*]:-} == "${S_LN[$1]}" ]]; then
			hit=1
			[[ -n $2 ]] && printf '%s\n' "$2"
		else printf '%s\n' "$l"; fi
	done < <(printf '%s' "$WF_OLD")) || return 1
	cmp -s "$TMPF" <(printf '%s' "$WF_OLD") || return 0
	[[ -n $2 && $2 == "${S_LN[$1]}" ]] && return 0
	rm -f -- "$TMPF"
	return 1
}
fstab_at() { # mount point [line] -> FI, its line's index ; 1 = none. Two lines may have one mount point.
	local i
	load_fstab ask || return 1
	[[ $1 == /* ]] || return 1 # swap has "none"
	for ((i = 0; i < ${#S_MP[@]}; i++)); do [[ -n ${2:-} && ${S_MP[$i]} == "$1" && ${S_LN[$i]} == "$2" ]] && FI=$i && return 0; done
	for ((i = 0; i < ${#S_MP[@]}; i++)); do [[ ${S_MP[$i]} == "$1" ]] && FI=$i && return 0; done
	return 1
}

do_fstab_remove() { # mount point [line]
	need_linux "fstab lines" || return
	if ! fstab_at "$1" "${2:-}"; then
		cli_same "$1 has no line in /etc/fstab"
		return
	fi
	term_open "Remove $1 from /etc/fstab"
	if ! fstab_without "$FI" ""; then
		cli_done 1
		term_close "the line was not found, or could not be written" "$RE"
		return
	fi
	printf '  It stays mounted until it is unmounted or the machine restarts.\n'
	put_fstab "$TMPF" "$1" "Remove the line?" && term_close "$1 is no longer in /etc/fstab" "$GR"
	rm -f -- "$TMPF"
}

do_edit() { # e
	local mp opts omp fs how="" own="" base note="It counts from the next mount: unmount and mount it (t), or restart."
	((SHEET == 4)) && sel_gi && [[ ${Y_KIND[$GI]} == fst ]] || {
		not_here e "it edits a line of /etc/fstab (MOUNTS)"
		return
	}
	need_linux "fstab lines" || return
	omp=${Y_ARG[$GI]}
	fstab_at "$omp" "${Y_X[$GI]}" || {
		toast "the line is gone: r reads again" "$YE"
		return
	}
	mp=$omp opts=${S_OP[$FI]} fs=${S_TY[$FI]} base=${S_OP[$FI]}
	term_open "Edit the line of $omp"
	printf '  %s\n\n' "${S_LN[$FI]}"
	form_new
	form_add mp "mount on" text "$mp" ""
	opt_field "$fs" edit
	form_run Next f_line opt_live || {
		term_close "unchanged"
		return
	}
	read -r -a a_ <<<"${S_LN[$FI]}"
	if ! fstab_without "$FI" "${a_[0]} $mp ${a_[2]} $opts ${a_[4]:-0} ${a_[5]:-0}"; then
		term_close "the line was not found, or could not be written" "$RE"
		return
	fi
	if cmp -s "$TMPF" /etc/fstab; then
		term_close "unchanged"
	else
		critical "$omp" && [[ $mp != "$omp" ]] && printf '  %s%s would no longer be mounted there.%s\n' "$YE" "$omp" "$R"
		if put_fstab "$TMPF" "$(critical "$omp" && printf %s "$omp" || printf %s "$mp")" "Write it?"; then
			term_close "written; it counts from the next mount" "$GR"
		fi
	fi
	rm -f -- "$TMPF"
}

# Who uses a mount point, as root: open files and folders of this mount namespace,
# and other namespaces (containers) that hold the same folder of the same file
# system: umount works then, and they keep it. A mount that follows ours goes with it.
# shellcheck disable=SC2016
USERS_SH='M=$1; export M
me=$(readlink /proc/self/ns/mnt) seen=" "
for p in /proc/[0-9]*; do
	n=$(readlink "$p/ns/mnt" 2>/dev/null) || continue # gone, or a zombie
	if [ "$n" = "$me" ]; then
		ls -ld "$p/cwd" "$p/root" "$p/exe" "$p"/fd/* 2>/dev/null | awk "{ m = ENVIRON[\"M\"]; i = index(\$0, \" -> \"); if (!i) next; t = substr(\$0, i + 4); if (t == m || index(t, m \"/\") == 1) { f = 1; exit } } END { exit !f }" && echo "${p#/proc/}"
		continue
	fi
	case $seen in *" $n "*) continue ;; esac
	seen="$seen$n "
	awk "function un(s) { gsub(/\\\\040/, \" \", s); gsub(/\\\\011/, \"\\t\", s); gsub(/\\\\134/, \"\\\\\", s); return s }
	function grp(k,  i) { for (i = 7; i <= NF && \$i != \"-\"; i++) if (index(\$i, k \":\") == 1) return substr(\$i, length(k) + 2); return \"\" }
	NR == FNR { if (un(\$5) == ENVIRON[\"M\"]) { d = \$3; r = \$4; g = grp(\"shared\") } next }
	d != \"\" && \$3 == d && (\$4 == r || r == \"/\" || index(\$4, r \"/\") == 1) && !(g != \"\" && (grp(\"shared\") == g || grp(\"master\") == g)) { f = 1; exit }
	END { exit !f }" /proc/self/mountinfo "$p/mountinfo" 2>/dev/null && echo "${p#/proc/}"
done | while read -r p; do [ "$p" = "$$" ] && continue; read -r n <"/proc/$p/comm" 2>/dev/null && printf "%s (%s)\n" "$n" "$p"; done'

users_of() { as_root sh -c "$USERS_SH" sh "$1" 2>/dev/null; } # mount point -> lines

do_mount() { # mount point
	need_linux mounting || return
	load_mounts
	if mnt_real "$1" && [[ ${M_TY[$MI]} != autofs ]]; then
		cli_same "$1 is mounted already"
		return
	fi
	if ! fstab_at "$1"; then
		toast "$1 has no line in /etc/fstab: i on MOUNTS makes one" "$YE"
		cli_done 1
		return
	fi
	term_open "Mount $1"
	printf '  %s\n\n' "${S_LN[$FI]}"
	if ! confirm_yes "  Mount it? [y/N] "; then
		term_close "unchanged"
		return
	fi
	[[ -d $1 ]] || run_shown as_root mkdir -p "$1"
	if run_shown as_root mount "$1"; then term_close "$1 is mounted" "$GR"; else term_close "$1 could not be mounted" "$RE"; fi
}

do_unmount() { # mount point
	local i who="" l mp=$1
	need_linux unmounting || return
	load_mounts
	if ! mnt_real "$mp"; then
		cli_same "$mp is not mounted"
		return
	fi
	mp=${M_MP[$MI]}
	mp_of "$(pwd -P)"
	if critical "$mp" || [[ $MPO == "$mp" ]]; then
		toast "$mp stays: the system, this toolbox or this session runs on it" "$RE"
		cli_done 1
		return
	fi
	for ((i = 0; i < ${#M_MP[@]}; i++)); do
		[[ ${M_MP[$i]} == "$mp"/* ]] || continue
		toast "${M_MP[$i]} is mounted below it: unmount that first" "$YE"
		cli_done 1
		return
	done
	term_open "Unmount $mp"
	i=0
	while IFS= read -r l; do
		i=$((i + 1))
		((i <= 12)) && who+="    $l"$'\n'
	done < <(users_of "$mp")
	if ((i)); then
		printf '  %sIn use by:%s\n\n%s' "$YE" "$R" "$who"
		((i > 12)) && printf '    … and %s more\n' $((i - 12))
		printf '\n  Stop them first (services, docker, proc), then try again.\n'
		cli_done 1
		term_close "$mp is in use: not unmounted" "$RE"
		return
	fi
	printf '  Nothing uses it.%s\n\n' "$(fstab_at "$mp" && printf ' It comes back at the next start (/etc/fstab).')"
	if ! confirm_yes "  Unmount it? [y/N] "; then
		term_close "unchanged"
	elif run_shown as_root umount "$mp"; then
		term_close "$mp is unmounted" "$GR"
	else term_close "$mp is still mounted" "$RE"; fi
}

smart_start() { # disk kind : bits 0-2 of the exit code are errors, the rest is the disk's state
	local rc
	as_root smartctl -t "$2" "$1"
	rc=$?
	return $((rc & 7))
}
do_smart() { # device [short|long]
	local dev=$1 k=${2:-}
	need_linux "self-tests" || return
	[[ $dev == /dev/* ]] || dev=/dev/$dev
	if ! [[ $dev =~ ^/dev/[a-zA-Z0-9]+$ && -b $dev ]]; then
		cli_bad "$dev is not a disk here"
		return
	fi
	if ! command -v smartctl >/dev/null 2>&1 && [[ ! -x /usr/sbin/smartctl ]]; then
		toast "smartctl is missing: install smartmontools" "$YE"
		cli_done 1
		return
	fi
	if [[ -n $k && $k != short && $k != long ]]; then
		cli_bad "\"$k\": short or long"
		return
	fi
	term_open "Self-test of $dev"
	if [[ -z $k ]] && ((! CLI_ON)); then
		form_new
		form_add k "test" pick short "short: minutes · long: hours, reads the whole disk" "short|long"
		form_note "The disk tests itself while it works; it can be slower meanwhile."
		form_run Start || {
			term_close "unchanged"
			return
		}
	elif ! confirm_yes "  Start a ${k:=short} self-test? The disk stays usable. [y/N] "; then
		term_close "unchanged"
		return
	fi
	if run_shown smart_start "$dev" "$k"; then term_close "started; the SMART sheet shows the result (r)" "$GR"; else term_close "no self-test was started" "$RE"; fi
}

do_scrub() { # name [start|stop] : md array, ZFS pool or btrfs mount point
	local n=$1 w=${2:-} i hit=-1 k st
	need_linux checks || return
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		case ${Y_KIND[$i]} in md | zfs | btr) [[ ${Y_ARG[$i]} == "$n" ]] && hit=$i ;; esac
	done
	if ((hit < 0)); then
		cli_bad "$n is no array, pool or btrfs mount point here"
		return
	fi
	k=${Y_KIND[$hit]} st=${Y_X[$hit]}
	if [[ -z $w ]]; then if [[ $st == idle ]]; then w=start; else w=stop; fi; fi
	if [[ $w == stop && $st == idle ]]; then
		cli_same "nothing runs on $n"
		return
	fi
	if [[ $w == start && $st != idle ]]; then
		if [[ $st == check || $st == run ]]; then cli_same "$n is being checked already"; else
			toast "$n is busy ($st)" "$YE"
			cli_done 1
		fi
		return
	fi
	if [[ $w == stop && $st != check && $st != run ]]; then # a rebuild is what saves the data
		toast "$n is in a $st: that is not stopped here" "$RE"
		cli_done 1
		return
	fi
	term_open "$([[ $w == start ]] && printf Check || printf 'Stop the check of') $n"
	[[ $w == start ]] && printf '  It reads everything and can take hours. The data stays usable; disks are slower.\n\n'
	if ! confirm_yes "  $([[ $w == start ]] && printf Start || printf Stop) it? [y/N] "; then
		term_close "unchanged"
		return
	fi
	case $k:$w in
	# Looked at again as root: a check may have become a rebuild since the scan.
	md:start) run_shown as_root sh -c "cd /sys/block/$n/md && [ \"\$(cat sync_action)\" = idle ] && echo check >sync_action" ;;
	md:stop) run_shown as_root sh -c "cd /sys/block/$n/md && [ \"\$(cat sync_action)\" = check ] && echo idle >sync_action" ;;
	zfs:start) run_shown as_root zpool scrub "$n" ;;
	zfs:stop) run_shown as_root zpool scrub -s "$n" ;;
	btr:start) run_shown as_root btrfs scrub start "$n" ;;
	btr:stop) run_shown as_root btrfs scrub cancel "$n" ;;
	esac
	if ((RC)); then term_close "that did not work" "$RE"; elif [[ $w == start ]]; then term_close "the check of $n runs (r shows how far)" "$GR"; else term_close "stopped" "$GR"; fi
}

do_trim() { # [mount point]
	need_linux trim || return
	if [[ -n ${1:-} ]]; then
		load_mounts
		mnt_at "$1" || {
			cli_bad "$1 is not mounted"
			return
		}
	fi
	term_open "Trim ${1:-every mounted file system}"
	printf '  Tells an SSD which blocks are free. Nothing is deleted that is not free already.\n\n'
	if ! confirm_yes "  Trim it now? [y/N] "; then
		term_close "unchanged"
	elif run_shown as_root fstrim -v "${1:--a}"; then
		term_close "trimmed" "$GR"
	else term_close "that did not work (not every disk or file system can)" "$RE"; fi
}

size_b() { # "10G", "500M", "+5G" with the present size -> SB, bytes ; 1 = no size
	local u=1048576
	[[ $1 =~ ^(\+?)([1-9][0-9]{0,6})(\.([0-9]))?([MGT])$ ]] || return 1
	case ${BASH_REMATCH[5]} in G) u=1073741824 ;; T) u=1099511627776 ;; esac
	SB=$((BASH_REMATCH[2] * u + ${BASH_REMATCH[4]:-0} * u / 10))
	[[ -n ${BASH_REMATCH[1]} ]] && SB=$((SB + ${2:-0}))
	return 0
}
lv_row() { # vg/lv -> LI ; 1 = no such volume
	local i
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do case ${Y_KIND[$i]} in lv | snap | pool) [[ ${Y_ARG[$i]} == "$1" ]] && LI=$i && return 0 ;; esac done
	return 1
}
vg_free() { # vg -> VF bytes
	local i
	VF=0
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == vg && ${Y_ARG[$i]} == "$1" ]] && VF=${Y_X[$i]}; done
	return 0
}
f_size() {
	size_b "$size" "${cur:-0}" && return 0
	form_bad size "a size such as 20G or 500M${cur:+, or +5G for more}"
	return 1
}

do_extend_lv() { # vg/lv [size]
	local lv=$1 size=${2:-} cur free i n
	local -a cmd=()
	need_linux extending || return
	if ! lv_row "$lv" || [[ ${Y_KIND[$LI]} == snap ]]; then
		cli_bad "$lv is no volume that can be extended"
		return
	fi
	cur=${Y_X[$LI]%%:*}
	vg_free "${lv%/*}"
	bytes "$VF"
	free=$KBH
	if [[ -n $size ]] && ! size_b "$size" "$cur"; then
		cli_bad "\"$size\": a size such as 20G or 500M, or +5G for more"
		return
	fi
	term_open "Extend $lv"
	if [[ -z $size ]]; then
		form_new
		form_add size "new size" text "" "now ${Y_VAL[$LI]}; $free are free in ${lv%/*}. 20G, or +5G for more"
		form_note "The file system in it grows too, while it is in use. Shrinking is not offered: it can lose data."
		form_run Next f_size || {
			term_close "unchanged"
			return
		}
		size_b "$size" "$cur"
	fi
	if ((SB <= cur)); then
		cli_done 1
		term_close "$lv is ${Y_VAL[$LI]} already; it is never made smaller" "$YE"
		return
	fi
	if [[ ${Y_X[$LI]} == *: ]] && ((SB - cur > VF)); then # not in a thin pool
		cli_done 1
		term_close "only $free are free in ${lv%/*}" "$RE"
		return
	fi
	i=${lv%/*} n=${lv#*/}
	i=/dev/mapper/${i//-/--}-${n//-/--}
	if ! dev_facts "/dev/$lv" && ! dev_facts "$i"; then
		cli_done 1
		term_close "$lv has no device here (not active?), so its file system cannot be seen" "$RE"
		return
	fi
	cmd=(lvextend -L "$((SB / 1048576))m" "$lv")
	case $DF_FS in
	ext[234] | xfs | btrfs) cmd=(lvextend -r -L "$((SB / 1048576))m" "$lv") ;;
	"") printf '  It has no file system: only the volume grows.\n' ;;
	*) printf '  %sIt holds %s: only the volume grows, that does not.%s\n' "$YE" "$DF_FS" "$R" ;;
	esac
	bytes "$SB"
	printf '  %s: %s → %s%s%s\n\n' "$lv" "${Y_VAL[$LI]}" "$B" "$KBH" "$R"
	if ! confirm_yes "  Extend it? It cannot be undone. [y/N] "; then
		term_close "unchanged"
	elif run_shown as_root "${cmd[@]}"; then
		term_close "$lv has $KBH" "$GR"
	else term_close "$lv was not extended" "$RE"; fi
}

do_grow() { # x on a partition : into the free space behind it
	local dev=$1 disk n fs mp="" a i pn
	need_linux "growing a partition" || return
	n=${dev#/dev/}
	if ! command -v growpart >/dev/null 2>&1; then
		toast "growpart is missing: install cloud-guest-utils (Debian) or cloud-utils-growpart" "$YE"
		return
	fi
	disk=$(readlink -f "/sys/class/block/$n/..")
	disk=${disk##*/}
	rw_rd "/sys/class/block/$n/partition"
	pn=$V
	[[ $pn =~ ^[0-9]+$ && -b /dev/$disk ]] || {
		toast "$dev is no partition" "$YE"
		return
	}
	term_open "Grow $dev"
	if ! as_root growpart --dry-run "/dev/$disk" "$pn"; then
		term_close "there is no free space right behind it" "$YE"
		return
	fi
	dev_facts "$dev"
	fs=$DF_FS
	if [[ $fs == linux_raid_member ]]; then # old metadata sits at its end: grown, the array no longer finds it
		term_close "$dev belongs to a RAID array: growing it can lose the member" "$RE"
		return
	fi
	load_mounts
	for ((i = 0; i < ${#M_DEV[@]}; i++)); do [[ ${M_DEV[$i]} == "$dev" ]] && mp=${M_MP[$i]} && break; done
	printf '\n  The partition gets the free space behind it, then %s grows. It cannot be undone.\n  A backup first is a good idea.\n\n' "${fs:-nothing in it}"
	ask_name a "  Type $n to go on: " "$n"
	if [[ $a != "$n" ]]; then
		term_close "unchanged"
		return
	fi
	run_shown as_root growpart "/dev/$disk" "$pn" || {
		term_close "$dev was not grown" "$RE"
		return
	}
	case $fs:$mp in
	ext[234]:*) run_shown as_root resize2fs "$dev" ;;
	xfs:/*) run_shown as_root xfs_growfs "$mp" ;;
	btrfs:/*) run_shown as_root btrfs filesystem resize max "$mp" ;;
	LVM2_member:*) run_shown as_root pvresize "$dev" ;;
	*)
		term_close "the partition is larger; ${fs:-what is in it} was not grown (mount it first)" "$YE"
		return
		;;
	esac
	if ((RC)); then term_close "the partition is larger, but $fs was not grown" "$RE"; else term_close "$dev and its $fs use the whole space" "$GR"; fi
}

lv_name_ok() { [[ $1 =~ ^[A-Za-z0-9_.+][A-Za-z0-9_.+-]{0,100}$ && $1 != . && $1 != .. && ! $1 =~ ^(snapshot|pvmove) ]]; }
f_newlv() {
	lv_name_ok "$name" || {
		form_bad name "letters, digits and _ . + - only"
		return 1
	}
	f_size
}

do_new_lv() { # i on LVM
	local what="" name="" size="" i vgs="" lvs="" list=""
	need_linux volumes || return
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		case ${Y_KIND[$i]} in
		vg) vgs+="${vgs:+|}volume in ${Y_ARG[$i]}" ;;
		lv) lvs+="|snapshot of ${Y_ARG[$i]}" ;;
		esac
	done
	list=$vgs$lvs
	if [[ -z $vgs ]]; then
		toast "no volume group here" "$YE"
		return
	fi
	term_open "New volume or snapshot"
	form_new
	form_add what "make" pick "" "" "$list"
	form_add name "name" text "" ""
	form_add size "size" text "" "20G or 500M; for a snapshot, room for what changes while it exists"
	form_note "A new volume is empty: give it a file system in the shell (mkfs), then add it on MOUNTS."
	form_run Next f_newlv || {
		term_close "unchanged"
		return
	}
	if [[ $what == snapshot* ]]; then
		make_snap "${what#snapshot of }" "$name" "$size"
		return
	fi
	size_b "$size"
	vg_free "${what#volume in }"
	bytes "$VF"
	if ((SB > VF)); then
		term_close "only $KBH are free in ${what#volume in }" "$RE"
		return
	fi
	if ! confirm_yes "  Make $name with $size in ${what#volume in }? [y/N] "; then
		term_close "unchanged"
	elif run_shown as_root lvcreate -y -n "$name" -L "$((SB / 1048576))m" "${what#volume in }"; then
		term_close "/dev/${what#volume in }/$name is there, empty" "$GR"
	else term_close "no volume was made" "$RE"; fi
}

make_snap() { # vg/lv name size : on the open action screen
	local thin
	lv_row "$1"
	thin=${Y_X[$LI]#*:}
	if [[ -z $thin ]]; then
		size_b "$3"
		vg_free "${1%/*}"
		bytes "$VF"
		if ((SB > VF)); then
			cli_done 1
			term_close "only $KBH are free in ${1%/*}" "$RE"
			return
		fi
		printf '  It takes %s in %s. When more than that changes, the snapshot is lost (the volume is not).\n\n' "$3" "${1%/*}"
	fi
	if ! confirm_yes "  Make the snapshot $2 of $1? [y/N] "; then
		term_close "unchanged"
		return
	fi
	if [[ -n $thin ]]; then
		run_shown as_root lvcreate -y -s -kn -n "$2" "$1"
	else run_shown as_root lvcreate -y -s -n "$2" -L "$((SB / 1048576))m" "$1"; fi
	if ((RC)); then term_close "no snapshot was made" "$RE"; else term_close "${1%/*}/$2 is there" "$GR"; fi
}
do_snap() { # vg/lv name [size] : the verb
	need_linux snapshots || return
	if ! lv_row "$1" || [[ ${Y_KIND[$LI]} != lv ]]; then
		cli_bad "$1 is no volume here"
	elif ! lv_name_ok "$2"; then
		cli_bad "\"$2\" is not a name for a snapshot"
	elif [[ ${Y_X[$LI]} == *: ]] && ! size_b "${3:-}"; then
		cli_bad "a snapshot of $1 needs a size, such as 2G"
	elif lv_row "${1%/*}/$2"; then
		cli_bad "${1%/*}/$2 exists already"
	else
		term_open "Snapshot of $1"
		make_snap "$1" "$2" "${3:-}"
	fi
}

do_snap_remove() { # vg/lv
	local a
	need_linux snapshots || return
	if ! lv_row "$1"; then
		cli_same "$1 is not here"
		return
	fi
	if [[ ${Y_KIND[$LI]} != snap ]]; then
		toast "$1 is a volume, not a snapshot: lvremove stays in the shell" "$RE"
		cli_done 1
		return
	fi
	if [[ ${Y_NOTE[$LI]} == *" · in use"* ]]; then
		toast "$1 is mounted or open: unmount it first" "$YE"
		cli_done 1
		return
	fi
	term_open "Remove the snapshot $1"
	a=$(as_root lvs --noheadings -o lv_attr "$1" 2>/dev/null) # as it is now, not as scanned
	a=${a//[[:space:]]/}
	if [[ $a != [sSV]* ]]; then
		cli_done 1
		term_close "$1 is no snapshot now (lvs says \"$a\"): nothing removed" "$RE"
		return
	fi
	printf '  %s\n  What only the snapshot has is lost.\n\n' "${Y_NOTE[$LI]}"
	ask_name a "  Type $1 to go on: " "$1"
	if [[ $a != "$1" ]]; then
		cli_done 1
		term_close "nothing removed"
	elif run_shown as_root lvremove -y "$1"; then
		term_close "$1 is gone" "$GR"
	else term_close "$1 was not removed" "$RE"; fi
}

do_restore() { # U : one of our backups of fstab
	local pick=""
	need_linux backups || return
	wf_backups 'fstab.*'
	if [[ -z $WF_LIST ]]; then
		toast "no backups yet: one is made before every change of /etc/fstab" "$TX"
		return
	fi
	term_open "Restore /etc/fstab"
	form_new
	form_add pick "backup" pick "" "date and time" "$WF_LIST"
	form_run Show || {
		term_close "unchanged"
		return
	}
	wf_open "$WF_DIR/$pick" || {
		term_close "nothing changed: the backup cannot be read" "$RE"
		return
	}
	if cmp -s "$TMPF" /etc/fstab; then
		term_close "/etc/fstab is the same already"
	elif put_fstab "$TMPF" / "Put it back?"; then term_close "/etc/fstab restored" "$GR"; fi
	rm -f -- "$TMPF"
}

raw_one() { # cmd… : its output under its name, when it exists
	local n=$1
	[[ $n == as_root ]] && n=$2
	command -v "$n" >/dev/null 2>&1 || return 0
	printf '=== %s\n' "${*#as_root}"
	"$@" 2>&1 </dev/null
	printf '\n'
}
show_raw() { # sheet argument
	case $OSK:$1 in
	windows:*) sto_ps ;;
	macos:0 | macos:1) raw_one diskutil list && raw_one diskutil info -all ;;
	macos:5) raw_one iostat -d ;;
	macos:*) raw_one mount && raw_one df -h ;;
	*:0) raw_one lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,UUID,MOUNTPOINT,MODEL,SERIAL && raw_one as_root blkid ;;
	*:1) if [[ $2 == /dev/* ]]; then raw_one as_root smartctl -x "$2"; else raw_one as_root smartctl --scan; fi ;;
	*:2) raw_one cat /proc/mdstat && raw_one zpool status -v && raw_one as_root btrfs filesystem show ;;
	*:3) raw_one as_root vgs -v && raw_one as_root lvs -a -v && raw_one as_root pvs -v ;;
	*:4) raw_one cat /etc/fstab && raw_one findmnt && raw_one df -h ;;
	*:5) raw_one iostat -dx 1 2 && raw_one cat /proc/diskstats ;;
	*:6) raw_one as_root exportfs -v && raw_one nfsstat -m && raw_one cat /etc/exports ;;
	esac
}
do_raw() { # v
	local a="" s=$SHEET
	action_busy && return
	if [[ -n $FX ]]; then
		toast "saved output is shown: no raw output" "$YE"
		return
	fi
	sel_gi && a=${Y_ARG[$GI]}
	term_open "${SHEET_FULL[$s]}, raw"
	page show_raw "$s" "$a"
	term_close
}

show_verify() {
	if findmnt --help 2>/dev/null | grep -q -- --verify; then findmnt --verify --verbose; else
		fstab_errs /etc/fstab
		if ((FE)); then printf '%s' "$FET"; else echo "Every line of /etc/fstab has the right form."; fi
	fi
}
do_test() { # T
	case $SHEET in
	0 | 1)
		sel_gi || return
		if [[ ${Y_KIND[$GI]} == disk || ${Y_KIND[$GI]} == smart ]]; then do_smart "${Y_ARG[$GI]}"; else not_here T "it starts a self-test on a disk"; fi
		;;
	4)
		need_linux "the test" || return
		term_open "Test of /etc/fstab"
		page show_verify
		term_close
		;;
	*) not_here T "it starts a disk's self-test (SMART) and tests /etc/fstab (MOUNTS)" ;;
	esac
}

do_new() { # i
	case $SHEET in
	3) do_new_lv ;;
	4) do_fstab_add ;;
	6) do_nfs ;;
	*) not_here i "it adds a volume (LVM), an fstab line (MOUNTS) or an NFS mount (SHARES)" ;;
	esac
}
do_remove() { # d
	sel_gi || return
	case ${Y_KIND[$GI]} in
	fst) do_fstab_remove "${Y_ARG[$GI]}" "${Y_X[$GI]}" ;;
	snap | lv) do_snap_remove "${Y_ARG[$GI]}" ;;
	*) not_here d "it removes an fstab line or a snapshot" ;;
	esac
}
do_toggle() { # t
	sel_gi || return
	case ${Y_KIND[$GI]} in
	fst | mnt | net) if [[ ${Y_VAL[$GI]} == "not mounted" ]]; then do_mount "${Y_ARG[$GI]}"; else do_unmount "${Y_ARG[$GI]}"; fi ;;
	*) not_here t "it mounts and unmounts (MOUNTS, SHARES)" ;;
	esac
}
do_extend() { # x
	sel_gi || return
	case ${Y_KIND[$GI]} in
	lv | pool) do_extend_lv "${Y_ARG[$GI]}" ;;
	part) do_grow "${Y_ARG[$GI]}" ;;
	*) not_here x "it extends a volume (LVM) or grows a partition (DEVICES)" ;;
	esac
}
key_scrub() { # R
	if sel_gi && [[ ${Y_KIND[$GI]} =~ ^(md|zfs|btr)$ ]]; then do_scrub "${Y_ARG[$GI]}"; else not_here R "it checks an array or a pool (RAID)"; fi
}
key_trim() { # c
	if ((SHEET == 4)) && sel_gi; then do_trim "$([[ ${Y_VAL[$GI]} == mounted ]] && printf %s "${Y_ARG[$GI]}")"; else not_here c "it trims a mounted file system (MOUNTS)"; fi
}

activate() { # Enter / o / second click
	action_busy && return
	sel_gi || return
	case ${Y_KIND[$GI]} in
	fst | mnt) do_toggle ;;
	md | zfs | btr) key_scrub ;;
	lv) do_extend ;;
	*) do_raw ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) && case "$EV" in
	KEY:t) do_toggle ;;
	KEY:i) do_new ;;
	KEY:e) do_edit ;;
	KEY:d) do_remove ;;
	KEY:x) do_extend ;;
	KEY:c) key_trim ;;
	KEY:R) key_scrub ;;
	KEY:T) do_test ;;
	KEY:v) do_raw ;;
	KEY:U) do_restore ;;
	KEY:O) sheet_jump "opens the disk tool for a mounted volume" ;;
	KEY:r) action_busy || start_scan "rescanned" ;;
	esac
	return 0
}

# --- Without a terminal -----------------------------------------------------------
need_libs() { # flag
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_NT_LIB_LOADED:-} && -n ${_DT_LIB_LOADED:-} && -n ${_FILES_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} ]] && return 0
	printf 'storage: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}

scan_now() {
	scan_apply <<EOT
$(scan_job)
EOT
}

cli_verb() { # one of tool.conf's verbs= (act_cli, lib/tui.sh)
	local v=$1 a=${2:-} b=${3:-}
	[[ $a == /* ]] && slashes a
	[[ $b == /* ]] && slashes b
	scan_now
	build_list
	case $v in
	mount) do_mount "$a" ;;
	unmount) do_unmount "$a" ;;
	fstab-add) do_fstab_add "$a" "$b" "${4:-}" ;;
	fstab-remove) do_fstab_remove "$a" ;;
	smart-test) do_smart "$a" "${3:-short}" ;;
	scrub) do_scrub "$a" start ;;
	scrub-stop) do_scrub "$a" stop ;;
	trim) do_trim "$a" ;;
	extend) do_extend_lv "$a" "${3:-}" ;;
	snapshot) do_snap "$a" "${3:-}" "${4:-}" ;;
	snapshot-remove) do_snap_remove "$a" ;;
	esac
}

tool_check() { # --check [NAME]… : lib/check.sh holds the contract
	local n
	need_libs --check || return 3
	ck_begin storage "$@" || return "$CK_RC"
	scan_now
	((${#Y_KEY[@]})) || ck_add unknown - "nothing here tells about disks and mounts"
	rw_check
	for n in smart raid scrub lvm mounts shares; do # known names, nothing to say
		[[ " ${RC_NM[*]:-} " == *" $n "* ]] || ck_add na $n "nothing of this kind here"
	done
	ck_end
}

print_json() { # --list --json
	need_libs --json || return 1
	scan_now
	js_open storage
	js_val problem "${F_bad#* }"
	rw_json
	js_close
}

print_plain() {
	need_libs --list || return 1
	printf '\n  %s %s\n' "STORAGE" "$TOOLBOX_VERSION"
	scan_now
	rw_plain
	printf '\n  %s\n\n' "Run ./cli.sh storage in a terminal for the interactive UI."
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
	[[ -n ${_TUI_LIB_LOADED:-} ]] && cli_help
	return 0
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} || -z ${_FILES_LIB_LOADED:-} || -z ${_ROWS_LIB_LOADED:-} || -z ${_NT_LIB_LOADED:-} || -z ${_DT_LIB_LOADED:-} ]]; then
		printf 'storage: missing shared libraries in %s\n' "$SCRIPT_DIR/../../lib" >&2
		printf 'storage: the TUI needs the toolbox root (lib/ two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="STORAGE"
	TUI_DWG="STO-027"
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
			act_cli storage "$@"
			exit $?
		fi
		printf 'storage: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
