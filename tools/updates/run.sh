#!/usr/bin/env bash
# ============================================================================
#  UPDATE MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Pending updates of apt, dnf, yum, apk, pacman, zypper, brew, winget, scoop, choco
#  Keys   ↑↓ / j k  move     ←→ / Tab / 1-4  sheet     Enter / o  details
#         u upgrade the selected or marked   U upgrade all   S security only
#         H hold on / off   F download the package lists   L changelog
#         d remove orphans   O the disk tool   Space mark   a mark all
#         r rescan   / find   ? help   s settings
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Mouse  click tab/row · click again = Enter · wheel = scroll
#  Flags  -l / --list [--json]  every sheet as text (downloads no lists)
#         --check [NAME]…   security, pending, reboot, lists; exit 0-3
#         -h / --help  this
#  Env    UPD_WARN=50 UPD_SEC_CRIT=20 (packages)  UPD_STALE=14 (days)
#         UPD_TMO=60 seconds per command   UPD_FIXTURES=DIR saved output
#  Needs  one of these package managers; sudo to change anything on Linux
#  Config theme only (toolbox settings.conf)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Update Manager needs bash."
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
FX=${UPD_FIXTURES:-}
TMO=${UPD_TMO:-60}
[[ $TMO =~ ^[1-9][0-9]{0,3}$ ]] || TMO=60

TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
for _l in util check pkgs; do
	# shellcheck disable=SC1090
	[[ -r ${TUI_LIB%/*}/$_l.sh ]] && . "${TUI_LIB%/*}/$_l.sh"
done
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$ROOT_DIR"

# --- State ------------------------------------------------------------------
SHEETS=4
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
TUI_NAME="Update Manager"
SUBTITLE="pending package updates"
SHEET_FULL=(PENDING HELD HISTORY SYSTEM)
SHEET_ABBR=(PEND HELD HIST SYS)
SHEET_COUNTED=(1 1 0 0)
MARK_ACT="u upgrade them"
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="details"
MARKS=" "
NMARK=0
F_MK=()
LOADED=0
JOB="" # scan
BUSY_MSG=""
SCAN_MSG=""
CNT=(0 0 0 0)

B_BK=() B_AT=() B_ERR=()                                         # managers
P_BK=() P_NAME=() P_OLD=() P_NEW=() P_SRC=() P_SEC=() P_FLAG=()  # pending
H_BK=() H_NAME=() H_VER=() H_HOW=()                              # held
T_BK=() T_WHEN=() T_ACT=() T_N=() T_CMD=() T_PK=() T_ID=()       # history
Y_KEY=() Y_VAL=() Y_CODE=() Y_NOTE=()                            # system
O_BK=() O_NAME=()                                                # orphans
NSEC=0 NPATCH=0 NERR=0 STALE="" REBOOT="" RBS=""
SECU="" WARNS="" # why security is unknown; what a manager left out
NOW0=0 # epoch when SECONDS was 0
if [[ -n ${EPOCHSECONDS:-} ]]; then NOW0=$((EPOCHSECONDS - SECONDS)); else NOW0=$(($(date +%s) - SECONDS)); fi
NUM() { if [[ ${!1:-} =~ ^[0-9]{1,6}$ ]]; then printf -v "$1" '%s' "$((10#${!1}))"; else printf -v "$1" '%s' "$2"; fi; }
NUM UPD_WARN 50
NUM UPD_SEC_CRIT 20
NUM UPD_STALE 14

# --- Scan ---------------------------------------------------------------------
# Every command's output goes to a file ($TD/NAME, its exit code in NAME.rc), all
# of them at once; UPD_FIXTURES is such a folder, with the managers in "managers".
cap() { # name cmd…
	local n=$1
	shift
	[[ -n $FX ]] || ut_cap "$TD" "$n" "$TMO" ${RD[@]+"${RD[@]}"} "$@"
}
rc_of() { ut_rc "$TD" "$1"; } # name -> RCN

newest() { # file… -> the newest change time, epoch ("" = none is there)
	local f
	local -a have=()
	for f; do [[ -e $f ]] && have+=("$f"); done
	((${#have[@]})) || return 0
	{ stat -c %Y "${have[@]}" 2>/dev/null || stat -f %m "${have[@]}" 2>/dev/null; } | LC_ALL=C awk '$1 > m { m = $1 } END { if (m) print m }'
}

lists_at() { # bk : when its package lists were downloaded; "live" = it asks its source every time
	[[ -n $FX ]] && {
		cat "$TD/$1.lists" 2>/dev/null
		return
	}
	case $1 in
	apt)
		# No index at all (a fresh container): never downloaded. The change time (not
		# the server's date) moves when apt has checked the file, the folders also
		# when every download failed.
		set -- /var/lib/apt/lists/*Release
		[[ -e $1 ]] && stat -c %Z "$@" 2>/dev/null | sort -n | tail -n 1
		;;
	dnf | yum) newest /var/cache/dnf/*.solv /var/cache/libdnf5/*/solv/*.solv /var/cache/libdnf5/*/repodata /var/cache/yum/*/*/*/repomd.xml ;;
	apk) newest /var/cache/apk/APKINDEX* /etc/apk/cache/APKINDEX* ;;
	pacman) newest /var/lib/pacman/sync/*.db ;;
	zypper) newest /var/cache/zypp/raw/*/cookie /var/cache/zypp/raw/*/repodata/repomd.xml ;;
	brew) newest "$HOME/Library/Caches/Homebrew/api/"*.json "$HOME/.cache/Homebrew/api/"*.json /home/linuxbrew/.linuxbrew/Homebrew/.git/FETCH_HEAD /opt/homebrew/.git/FETCH_HEAD ;;
	*) echo live ;;
	esac
}

# The managers' own logs -> T lines, newest first. The manager and the number of
# transactions come in as bk and max.
# shellcheck disable=SC2016
HIST_AWK='
function cl(s) { gsub(/\|/, "!", s); gsub(/[\001-\037\177]/, " ", s); sub(/^ +/, "", s); sub(/ +$/, "", s); return s }
function put(when, act, n, cmd, pk, id) { r[++k] = "T|" bk "|" cl(when) "|" cl(act) "|" n "|" cl(cmd) "|" substr(cl(pk), 1, 4000) "|" id }
function flush_() { if (n) put(w, act, n, cmd, pk, ""); w = act = cmd = pk = ""; n = 0; split("", seen) }
function one(a, p) { n++; pk = pk (pk == "" ? "" : ", ") p; if (!(a in seen)) { seen[a] = 1; act = act (act == "" ? "" : ", ") a } }
bk == "apt" {
	if (/^Start-Date: /) { flush_(); w = substr($0, 13); sub(/  /, " ", w); next }
	if (/^Commandline: /) { cmd = substr($0, 14); next }
	if (/^(Install|Upgrade|Remove|Purge|Downgrade|Reinstall): /) {
		a = tolower($1); sub(/:$/, "", a); s = substr($0, length(a) + 3)
		c = split(s, q, /\), /)
		for (i = 1; i <= c; i++) { x = q[i]; sub(/\)$/, "", x); sub(/:[a-z0-9]+ \(/, " (", x); sub(/ \(/, " ", x); sub(/, automatic$/, "", x); sub(/, /, " > ", x); one(a, x) }
	}
	next
}
bk == "pacman" {
	if (/\[PACMAN\] Running /) { flush_(); w = substr($1, 2, 19); sub(/T/, " ", w); cmd = $0; sub(/.*Running ./, "", cmd); sub(/.$/, "", cmd); next }
	if (/\[ALPM\] transaction started/ && n) { flush_() }
	if (match($0, /\[ALPM\] (installed|upgraded|removed|downgraded|reinstalled) /)) {
		if (w == "") { w = substr($1, 2, 19); sub(/T/, " ", w) }
		s = $0; sub(/.*\[ALPM\] /, "", s); a = s; sub(/ .*/, "", a); sub(/^[a-z]+ /, "", s); sub(/ \(/, " ", s); sub(/\)$/, "", s); sub(/ -> /, " > ", s)
		sub(/ed$/, "", a); if (a ~ /^(upgrad|remov|downgrad)$/) a = a "e"; one(a, s)
	}
	next
}
bk == "zypper" {
	c = split($0, q, "|"); if ($0 ~ /^#/ || c < 3) next
	a = q[2]; sub(/ +$/, "", a)
	if (a == "command") { flush_(); w = q[1]; cmd = q[4]; gsub(/\047/, "", cmd); next }
	if (a == "install" || a == "remove") { if (w == "") w = q[1]; one(a, q[3] " " q[4]) }
	next
}
bk == "dnf" || bk == "yum" { # history list: dnf 4 separates with |, dnf 5 does not; newest first already
	if (!match($0, /[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9](:[0-9][0-9])?/)) next
	a = substr($0, 1, RSTART - 1); w = substr($0, RSTART, 16); s = substr($0, RSTART + RLENGTH)
	if (split(a, q, /[ |]+/) < 1) next
	sub(/^ +/, "", a); id = a; sub(/[^0-9].*/, "", id); sub(/^[0-9]+[ |]*/, "", a); gsub(/[ |]+$/, "", a)
	act = s; gsub(/[^A-Za-z, ]/, "", act); sub(/^ +/, "", act); sub(/ +(EE|E|L|P)? *$/, "", act)
	c = 0; if (match(s, /[0-9]+/)) c = substr(s, RSTART, RLENGTH)
	if (id != "" && ++d <= max) print "T|" bk "|" w "|" cl(act) "|" c "|" cl(a) "||" id
}
END { flush_(); for (i = k; i > 0 && i > k - max; i--) print r[i] }'

hist_of() { # bk
	local f
	local -a l=()
	if [[ -n $FX ]]; then
		[[ -r $TD/$1.hist ]] && l=("$TD/$1.hist")
	else
		case $1 in
		apt) for f in /var/log/apt/history.log.1.gz /var/log/apt/history.log; do [[ -r $f ]] && l+=("$f"); done ;;
		pacman) [[ -r /var/log/pacman.log ]] && l=(/var/log/pacman.log) ;;
		zypper) [[ -r /var/log/zypp/history ]] && l=(/var/log/zypp/history) ;;
		dnf | yum) l=("$TD/$1.hist") ;;
		esac
	fi
	for f in ${l[@]+"${l[@]}"}; do
		if [[ $f == *.gz ]]; then gzip -dc "$f" 2>/dev/null; else tail -n 20000 "$f" 2>/dev/null; fi
	done | LC_ALL=C awk -v bk="$1" -v max=100 "$HIST_AWK"
}

h_put() { # bk name version how
	local v=${3//|/!}
	printf 'H|%s|%s|%s|%s\n' "$1" "${2//[|[:cntrl:]]/}" "${v//[[:cntrl:]]/}" "$4"
}

held_of() { # bk : what an upgrade skips
	local l a b c f=$TD/$1.held n=""
	local -a w
	[[ -r $f ]] || return 0
	while IFS= read -r l; do
		l=${l%$'\r'}
		[[ -n $l ]] || continue
		case $1 in
		apt) h_put apt "$l" "" "apt-mark hold" ;;
		dnf | yum)
			if [[ $l == "Package name: "* ]]; then # dnf 5: the version is on a later line
				[[ -n $n ]] && h_put "$1" "$n" "" versionlock
				n=${l#*: }
			elif [[ -n $n && $l == *" = "* ]]; then
				h_put "$1" "$n" "${l##* = }" versionlock
				n=""
			elif [[ $l =~ ^!?(.+)-([0-9]+:)?([^-]+-[^-]+)$ && $l != *" "* ]]; then
				h_put "$1" "${BASH_REMATCH[1]}" "${BASH_REMATCH[3]%.\*}" versionlock
			fi
			;;
		# Only NAME=VERSION; a range (< > ~) still upgrades within it.
		apk) [[ $l =~ ^[^\<\>=~]+=[^~] ]] && h_put apk "${l%%[<>=~]*}" "${l#"${l%%[<>=~]*}"}" /etc/apk/world ;;
		pacman)
			[[ $l =~ ^[[:space:]]*(IgnorePkg|IgnoreGroup)[[:space:]]*=[[:space:]]*(.*)$ ]] || continue
			n=${BASH_REMATCH[1]}
			read -r -a w <<<"${BASH_REMATCH[2]}"
			for a in ${w[@]+"${w[@]}"}; do h_put pacman "$a" "" "$n"; done
			n=""
			;;
		zypper)
			IFS='|' read -r a b c _ <<<"$l"
			[[ $a == *[0-9]* && $c == *package* ]] && b=${b// /} && h_put zypper "$b" "" "zypper lock"
			;;
		brew) h_put brew "${l%% *}" "" "brew pin" ;;
		winget)
			[[ $l == *" Pinning"* || $l == *" Gating"* || $l == *" Blocking"* ]] || continue
			for a in $l; do [[ $a == *.* && $a == *[A-Za-z]* ]] && h_put winget "$a" "" "winget pin" && break; done
			;;
		choco) [[ $l == *"|"* ]] && h_put choco "${l%%|*}" "${l#*|}" "choco pin" ;;
		esac
	done <"$f"
	[[ -n $n ]] && h_put "$1" "$n" "" versionlock
	return 0
}

orph_of() { # bk : packages nothing needs any more
	local l a b c f=$TD/$1.orphans
	[[ -r $f ]] || return 0
	while IFS= read -r l; do
		a=""
		case $1 in
		apt) [[ $l == "Remv "* ]] && a=${l#Remv } && a=${a%% *} ;;
		zypper)
			IFS='|' read -r _ _ b c _ <<<"$l"
			b=${b// /}
			[[ -n $c && $b != Name && $b != *-- ]] && a=$b
			;;
		brew) [[ $l != *" "* && $l != ==* ]] && a=$l ;;
		*) [[ $l != *" "* ]] && a=$l ;;
		esac
		[[ -n $a ]] && printf 'O|%s|%s\n' "$1" "${a//[|[:cntrl:]]/}"
	done <"$f"
	return 0
}

y() { # key value code note
	local v=${2//|/!} n=${4//|/!}
	printf 'Y|%s|%s|%s|%s\n' "$1" "${v//[[:cntrl:]]/ }" "$3" "${n//[[:cntrl:]]/ }"
}

sys_of() { # the SYSTEM rows that do not come from the package rows
	local bk l v s kern="" rc=""
	local -a d=()
	if [[ -n $FX ]]; then
		cat "$TD/system" 2>/dev/null
		return 0
	fi
	for bk in ${PK_BKS[@]+"${PK_BKS[@]}"}; do
		v=""
		[[ -r $TD/$bk.ver ]] && while IFS= read -r l; do [[ $l =~ [0-9]+\.[0-9]+[0-9.]* ]] && v=${BASH_REMATCH[0]} && break; done <"$TD/$bk.ver"
		y "$bk" "${v:-installed}" g "package manager"
	done
	case $OSTYPE in
	linux*)
		read -r kern 2>/dev/null </proc/sys/kernel/osrelease
		rc_of needs
		[[ $RCN == [01] ]] && rc=$RCN
		# In a container the kernel is the host's.
		[[ -e /.dockerenv || -e /run/.containerenv ]] && kern=""
		l=0
		[[ " ${PK_BKS[*]} " == *" apt "* ]] && l=1
		pk_reboot /var/run/reboot-required /var/run/reboot-required.pkgs "$rc" "$kern" /lib/modules $l
		;;
	msys* | cygwin*)
		PK_RB=0 PK_RBT="" # reg.exe: 0 = the key is there, 1 = it is not
		for l in "boot_cbs:component servicing" "boot_wu:Windows Update"; do
			rc_of "${l%%:*}"
			case $RCN in
			0) PK_RB=1 PK_RBT+="${PK_RBT:+ and }${l#*:}" ;;
			1) ;;
			*) [[ $PK_RB == 1 ]] || PK_RB="" ;;
			esac
		done
		case $PK_RB in
		1) PK_RBT="a restart is pending for $PK_RBT" ;;
		0) PK_RBT="no pending restart (servicing, Windows Update)" ;;
		*) PK_RBT="reg.exe gave no answer" ;;
		esac
		;;
	*) PK_RB="" PK_RBT="macOS says so itself: System Settings › Software Update" ;;
	esac
	case $PK_RB in 1) y restart needed y "$PK_RBT" ;; 0) y restart "not needed" g "$PK_RBT" ;; *) y restart unknown d "$PK_RBT" ;; esac
	for bk in ${PK_BKS[@]+"${PK_BKS[@]}"}; do
		d=()
		case $bk in
		apt)
			v=off
			while IFS= read -r l; do [[ $l == *Unattended-Upgrade\ *'"'[1-9]* ]] && v=on; done <"$TD/apt.auto"
			if [[ $v == on ]]; then y automatic on g "unattended-upgrades installs security updates by itself"; else y automatic off d "unattended-upgrades is not switched on (dpkg-reconfigure unattended-upgrades)"; fi
			d=(/var/cache/apt/archives)
			;;
		dnf | yum)
			v=off
			[[ -r $TD/dnf.auto ]] && while IFS= read -r l; do [[ $l == enabled ]] && v=on; done <"$TD/dnf.auto"
			if [[ $v == on ]]; then y automatic on g "a dnf-automatic / yum-cron timer is enabled"; else y automatic off d "no dnf-automatic timer is enabled"; fi
			d=(/var/cache/dnf /var/cache/libdnf5 /var/cache/yum)
			;;
		apk) d=(/var/cache/apk) ;;
		pacman) d=(/var/cache/pacman/pkg) ;;
		zypper) d=(/var/cache/zypp) ;;
		brew) d=("$HOME/Library/Caches/Homebrew" "$HOME/.cache/Homebrew") ;;
		esac
		s=0
		for l in ${d[@]+"${d[@]}"}; do
			[[ -d $l ]] || continue
			v=$(du -sk "$l" 2>/dev/null)
			v=${v%%[!0-9]*}
			s=$((s + ${v:-0}))
		done
		if ((s)); then
			kb_human "$s"
			y "$bk cache" "$KBH" d "downloaded packages and lists; the disk tool (O) cleans them"
		fi
	done
}

scan_job() { # -> scan lines on stdout
	local bk i at err
	local -a RD=()
	if [[ -n $FX ]]; then
		TD=$FX PK_BKS=()
		read -r -a PK_BKS <"$FX/managers"
	else
		TD=$(mktemp -d "${TMPDIR:-/tmp}/updates.XXXXXX") || return 1
		# shellcheck disable=SC2064
		trap "rm -rf -- '$TD'" EXIT
		trap 'exit 130' INT TERM HUP
		pk_find
	fi
	export ZYPP_LOCK_TIMEOUT=30 # another zypper may be at work
	for bk in ${PK_BKS[@]+"${PK_BKS[@]}"}; do
		RD=()
		if [[ $bk == zypper ]]; then # 5-10 s each; as root one locks the others out
			(
				trap - EXIT
				turn() { ((${EUID:-1})) || wait; }
				pk_cmd zypper && cap zypper.pending "${PK_C[@]}"
				turn
				pk_sec_cmd zypper && cap zypper.sec "${PK_C[@]}"
				turn
				cap zypper.held env LC_ALL=C zypper -q ll
				turn
				cap zypper.orphans env LC_ALL=C zypper -n -q --no-refresh packages --unneeded
				turn
				cap zypper.ver zypper --version
				wait
			) &
			continue
		fi
		# dnf keeps its lists and its history for root; a scan never asks for a password.
		[[ -z $FX && $bk == [dy][nu][fm] && ${EUID:-1} != 0 ]] && sudo -n true 2>/dev/null && RD=(sudo -n)
		pk_cmd "$bk" && cap "$bk.pending" "${PK_C[@]}"
		pk_sec_cmd "$bk" && cap "$bk.sec" "${PK_C[@]}"
		case $bk in
		apt)
			cap apt.held apt-mark showhold
			cap apt.full env LC_ALL=C apt-get -s -o Debug::NoLocking=true --ignore-hold dist-upgrade
			cap apt.orphans env LC_ALL=C apt-get -s -o Debug::NoLocking=true autoremove
			cap apt.auto apt-config dump APT::Periodic::Unattended-Upgrade
			cap apt.ver apt-get --version
			;;
		dnf | yum)
			cap "$bk.held" "$bk" -C -q versionlock list
			cap "$bk.orphans" "$bk" -C -q repoquery --unneeded
			cap "$bk.hist" env LC_ALL=C "$bk" -C -q history list
			cap "$bk.ver" "$bk" --version
			command -v needs-restarting >/dev/null 2>&1 && cap needs needs-restarting -r
			command -v systemctl >/dev/null 2>&1 && cap dnf.auto systemctl is-enabled dnf-automatic.timer dnf-automatic-install.timer dnf5-automatic.timer yum-cron.service
			;;
		apk)
			cap apk.held cat /etc/apk/world
			cap apk.full apk upgrade -s --cache-max-age 9999999 # minutes: no download
			cap apk.ver apk --version
			;;
		pacman)
			cap pacman.held cat /etc/pacman.conf
			# What only they need goes with them, so it is on the list too.
			cap pacman.orphans sh -c 'q=$(pacman -Qtdq) || exit 0; pacman -Rs --print --print-format %n $q'
			cap pacman.ver pacman --version
			;;
		brew)
			cap brew.held brew list --pinned
			cap brew.orphans env HOMEBREW_NO_AUTO_UPDATE=1 brew autoremove --dry-run
			cap brew.ver brew --version
			;;
		winget)
			cap winget.held winget pin list --disable-interactivity
			cap winget.ver winget --version
			;;
		scoop) ;;
		choco)
			cap choco.held choco pin list -r
			cap choco.ver choco --version
			;;
		esac
	done
	case $OSTYPE in msys* | cygwin*)
		bk='HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion'
		cap boot_cbs env MSYS_NO_PATHCONV=1 reg.exe query "$bk\\Component Based Servicing\\RebootPending"
		cap boot_wu env MSYS_NO_PATHCONV=1 reg.exe query "$bk\\WindowsUpdate\\Auto Update\\RebootRequired"
		;;
	esac
	RD=()
	wait
	for bk in ${PK_BKS[@]+"${PK_BKS[@]}"}; do
		pk_reset
		rc_of "$bk.pending"
		err=""
		if [[ ! -r $TD/$bk.pending ]] || ! pk_read "$bk" "$RCN" <"$TD/$bk.pending"; then
			err="exit code $RCN"
			[[ -r $TD/$bk.pending.err ]] && while IFS= read -r i; do [[ -n ${i//[[:space:]]/} ]] && err=${i//|/!}; done <"$TD/$bk.pending.err"
		fi
		rc_of "$bk.sec"
		if [[ $RCN == 0 || $bk$RCN == zypper100 ]]; then
			pk_read_sec "$bk" <"$TD/$bk.sec"
		elif [[ -z $err ]] && pk_sec_cmd "$bk"; then
			i="the security query failed (exit code $RCN)"
			[[ $RCN == 5 ]] && i="the repositories publish no security advisories"
			[[ $RCN == 5 && ${#PK_NAME[@]} == 0 ]] || printf 'S|%s|%s\n' "$bk" "$i"
		fi
		rc_of "$bk.full"
		if ((RCN == 0)); then
			pk_read_kept "$bk" <"$TD/$bk.full"
		elif [[ $bk == apk && -z $err && -r $TD/apk.full ]]; then
			i="apk cannot work out an upgrade (exit code $RCN)"
			while IFS= read -r at; do [[ $at == *breaks:* ]] && i="apk cannot work out an upgrade:${at#*breaks:}"; done < <(cat "$TD/apk.full" "$TD/apk.full.err" 2>/dev/null)
			printf 'W|apk|%s\n' "${i//|/!}"
		fi
		[[ $bk == zypper && -z $err ]] && while IFS= read -r at; do
			[[ $at == *"metadata expired"* ]] && y "zypper source" expired y "${at#Warning: }: it may get no updates any more"
		done <"$TD/zypper.pending"
		# A repository that was left out hides updates, and the exit code is 0.
		[[ -z $err && -r $TD/$bk.pending.err ]] && while IFS= read -r at; do
			case $at in *"gnoring repositor"* | *[Ff]"ailed loading"* | *[Ff]"ailed to "* | *[Ss]kipping* | *"no cache for"*)
				i=${at//|/!}
				printf 'W|%s|%s\n' "$bk" "${i//[[:cntrl:]]/ }"
				break
				;;
			esac
		done <"$TD/$bk.pending.err"
		# rpm knows the installed versions that dnf does not print.
		if [[ $bk == dnf || $bk == yum ]] && ((${#PK_NAME[@]})); then
			[[ -n $FX ]] || rpm -q --qf '%{NAME}.%{ARCH}|%{EVR}\n' "${PK_NAME[@]}" >"$TD/$bk.old" 2>/dev/null
			at=$'\n'$(cat "$TD/$bk.old" 2>/dev/null)$'\n'
			for ((i = 0; i < ${#PK_NAME[@]}; i++)); do
				[[ $at == *$'\n'"${PK_NAME[$i]}|"* ]] || continue
				PK_OLD[i]=${at##*$'\n'"${PK_NAME[$i]}|"}
				PK_OLD[i]=${PK_OLD[$i]%%$'\n'*}
			done
		fi
		at=$(lists_at "$bk")
		printf 'B|%s|%s|%s\n' "$bk" "${at:-0}" "${err//[[:cntrl:]]/ }"
		[[ $bk == zypper ]] && printf 'N|zypper|%s\n' "$PK_NSEC"
		for ((i = 0; i < ${#PK_NAME[@]}; i++)); do
			printf 'P|%s|%s|%s|%s|%s|%s|%s\n' "$bk" "${PK_NAME[$i]}" "${PK_OLD[$i]}" "${PK_NEW[$i]}" "${PK_SRC[$i]}" "${PK_SEC[$i]}" "${PK_FLAG[$i]}"
		done
		held_of "$bk"
		orph_of "$bk"
		hist_of "$bk"
	done
	sys_of
	[[ -n $FX ]] || rm -rf -- "$TD"
	return 0
}

scan_apply() { # stdin: scan_job output
	local k a b c d e f g i j old w
	B_BK=() B_AT=() B_ERR=()
	P_BK=() P_NAME=() P_OLD=() P_NEW=() P_SRC=() P_SEC=() P_FLAG=()
	H_BK=() H_NAME=() H_VER=() H_HOW=()
	T_BK=() T_WHEN=() T_ACT=() T_N=() T_CMD=() T_PK=() T_ID=()
	Y_KEY=() Y_VAL=() Y_CODE=() Y_NOTE=()
	O_BK=() O_NAME=()
	NSEC=0 NPATCH=0 NERR=0 STALE="" REBOOT="" RBS="" SECU="" WARNS=""
	while IFS='|' read -r k a b c d e f g; do
		case $k in
		B)
			B_BK+=("$a") B_AT+=("$b") B_ERR+=("$c")
			[[ -n $c ]] && NERR=$((NERR + 1))
			;;
		N) NPATCH=${b//[!0-9]/} ;;
		S) SECU+="${SECU:+; }$a: $b" ;;
		W)
			WARNS+="${WARNS:+; }$a: $b"
			Y_KEY+=("$a warning") Y_VAL+=(incomplete) Y_CODE+=(y) Y_NOTE+=("$b")
			;;
		P)
			P_BK+=("$a") P_NAME+=("$b") P_OLD+=("$c") P_NEW+=("$d") P_SRC+=("$e") P_SEC+=("$f") P_FLAG+=("$g")
			[[ $f == 1 ]] && NSEC=$((NSEC + 1))
			;;
		H) H_BK+=("$a") H_NAME+=("$b") H_VER+=("$c") H_HOW+=("$d") ;;
		T) T_BK+=("$a") T_WHEN+=("$b") T_ACT+=("$c") T_N+=("$d") T_CMD+=("$e") T_PK+=("$f") T_ID+=("$g") ;;
		Y)
			Y_KEY+=("$a") Y_VAL+=("$b") Y_CODE+=("$c") Y_NOTE+=("$d")
			case $a:$b in
			restart:needed) REBOOT=$d RBS=1 ;;
			"restart:not needed") RBS=0 ;;
			esac
			;;
		O) O_BK+=("$a") O_NAME+=("$b") ;;
		esac
	done
	[[ -n $SECU ]] && Y_KEY+=(security) Y_VAL+=(unknown) Y_CODE+=(y) Y_NOTE+=("$SECU")
	NPATCH=${NPATCH:-0}
	((NPATCH > NSEC)) && NSEC=$NPATCH
	# scoop says "held" on the pending row only.
	for ((i = 0; i < ${#P_NAME[@]}; i++)); do
		[[ ${P_BK[$i]} == scoop && ${P_FLAG[$i]} == kept ]] && H_BK+=(scoop) H_NAME+=("${P_NAME[$i]}") H_VER+=("${P_OLD[$i]}") H_HOW+=("scoop hold")
	done
	for ((i = 0; i < ${#B_BK[@]}; i++)); do
		old=${B_AT[$i]}
		if [[ -n ${B_ERR[$i]} ]]; then
			Y_KEY+=("${B_BK[$i]} answer") Y_VAL+=(none) Y_CODE+=(r) Y_NOTE+=("${B_ERR[$i]}")
		fi
		if [[ $old == live ]]; then
			Y_KEY+=("${B_BK[$i]} lists") Y_VAL+=(live) Y_CODE+=(g) Y_NOTE+=("it asks its source on every scan")
			continue
		fi
		ago_of "$old"
		w=g
		if ((old == 0)); then
			w=r AG=none
			STALE+="${STALE:+, }${B_BK[$i]}: never downloaded"
		elif ((NOW0 + SECONDS - old > UPD_STALE * 86400)); then
			w=y
			STALE+="${STALE:+, }${B_BK[$i]}: $AG old"
		fi
		Y_KEY+=("${B_BK[$i]} lists") Y_VAL+=("$AG") Y_CODE+=("$w")
		Y_NOTE+=("the age of the package lists; pending updates are only as new as they are (F downloads them)")
	done
	j=${#O_NAME[@]}
	# apk removes them by itself; the Windows managers do not know them.
	[[ " ${B_BK[*]:-} " =~ \ (apt|dnf|yum|pacman|zypper|brew)\  ]] && if ((j)); then
		Y_KEY+=(orphans) Y_VAL+=("$j") Y_CODE+=(y) Y_NOTE+=("${O_NAME[*]}")
	else Y_KEY+=(orphans) Y_VAL+=(none) Y_CODE+=(g) Y_NOTE+=("no package is left without a use"); fi
	CNT=("${#P_NAME[@]}" "${#H_NAME[@]}" "${#T_BK[@]}" "${#Y_KEY[@]}")
	LOADED=1
	return 0
}

ago_of() { # epoch -> AG
	local s=$((NOW0 + SECONDS - ${1:-0}))
	((s < 0)) && s=0
	if ((s < 3600)); then AG="$((s / 60))m"; elif ((s < 172800)); then AG="$((s / 3600))h"; else AG="$((s / 86400))d"; fi
}

start_scan() { # [toast when finished]
	SCAN_MSG=${1:-}
	JOB=scan
	BUSY_MSG="asking the package managers…"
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
		toast "could not read the package managers — press r to retry" "$RE"
	fi
	return 0
}

# --- Rows ---------------------------------------------------------------------
p_state() { # pending index -> SS / SC2
	if held_p "$1"; then
		SS=held SC2=d
	elif [[ ${P_FLAG[$1]} == kept ]]; then
		SS="held back" SC2=d
	elif [[ ${P_SEC[$1]} == 1 ]]; then
		SS=security SC2=r
	else SS=update SC2=y; fi
}

held_p() { # pending index : 0 when it is on the held list
	local i n=${P_NAME[$1]}
	[[ ${P_BK[$1]} == dnf || ${P_BK[$1]} == yum ]] && n=${n%.*}
	for ((i = 0; i < ${#H_NAME[@]}; i++)); do [[ ${H_NAME[$i]} == "$n" && ${H_BK[$i]} == "${P_BK[$1]}" ]] && return 0; done
	return 1
}

sheet_columns() {
	case $SHEET in
	0) COLH=(PACKAGE STATE INSTALLED AVAILABLE:22 VIA:7 FROM:30) ;;
	1) COLH=(PACKAGE HOW VERSION AVAILABLE:22 VIA:7) ;;
	2) COLH=(WHEN VIA PACKAGES ACTION:20 COMMAND:50) ;;
	3) COLH=(WHAT STATE "" NOTE:60) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 j v=-
	case $SHEET in
	0) ROWC=("${P_NEW[$i]:--}" "${P_BK[$i]}" "${P_SRC[$i]}") ;;
	1)
		for ((j = 0; j < ${#P_NAME[@]}; j++)); do
			[[ ${P_BK[$j]} == "${H_BK[$i]}" ]] && [[ ${P_NAME[$j]} == "${H_NAME[$i]}" || ${P_NAME[$j]%.*} == "${H_NAME[$i]}" ]] && v=${P_NEW[$j]:--}
		done
		ROWC=("$v" "${H_BK[$i]}")
		;;
	2) ROWC=("${T_ACT[$i]}" "${T_CMD[$i]}") ;;
	3) ROWC=("${Y_NOTE[$i]}") ;;
	esac
}

item_key() { # sheet index -> IK
	IK=""
	[[ $1 == 0 ]] && IK="${P_BK[$2]}:${P_NAME[$2]}"
	return 0
}

build_list() {
	local i pass nocase=0
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	case $SHEET in
	0)
		for pass in r y d; do # security first, what is held last
			for ((i = 0; i < ${#P_NAME[@]}; i++)); do
				p_state "$i"
				[[ $SC2 == "$pass" ]] || continue
				add_row "$i" "${P_NAME[$i]}" "$SS" "$SC2" "${P_OLD[$i]:--}" "${P_NAME[$i]} ${P_SRC[$i]} ${P_BK[$i]} $SS"
			done
		done
		;;
	1) for ((i = 0; i < ${#H_NAME[@]}; i++)); do add_row "$i" "${H_NAME[$i]}" "${H_HOW[$i]}" d "${H_VER[$i]:--}" "${H_NAME[$i]} ${H_BK[$i]}"; done ;;
	2) for ((i = 0; i < ${#T_BK[@]}; i++)); do add_row "$i" "${T_WHEN[$i]}" "${T_BK[$i]}" g "${T_N[$i]}" "${T_WHEN[$i]} ${T_ACT[$i]} ${T_CMD[$i]} ${T_PK[$i]}"; done ;;
	3) for ((i = 0; i < ${#Y_KEY[@]}; i++)); do add_row "$i" "${Y_KEY[$i]}" "${Y_VAL[$i]}" "${Y_CODE[$i]}" "" "${Y_KEY[$i]} ${Y_VAL[$i]} ${Y_NOTE[$i]}"; done ;;
	esac
	((nocase)) && shopt -u nocasematch
	COUNT=${#F_IDX[@]}
	list_sort
	((SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	((COUNT)) || OFF=0
	return 0
}

prim_label() {
	PRIM=details
	((SHEET == 3)) && sel_gi && case ${Y_KEY[$GI]} in
	*" lists") PRIM="download lists" ;;
	*" cache") PRIM="open disk" ;;
	orphans) PRIM="remove orphans" ;;
	esac
	return 0
}

jump_to() { JT=disk; } # the caches of the managers

build_details() { # [visible rows]
	local i w
	local -a a=()
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		if ((! LOADED)); then
			det_head "reading"
			dl_wrap "$DI" "asking the package managers…"
		elif [[ -n $QUERY ]]; then
			det_head "no match"
			dl_wrap "$TX" "Nothing matches “${QUERY}”. Esc clears the search."
		elif ((${#B_BK[@]} == 0)); then
			det_head "no package manager"
			dl_wrap "$TX" "None of apt, dnf, yum, apk, pacman, zypper, brew, winget, scoop or choco was found."
		elif ((SHEET == 0 && NERR)); then
			det_head "no answer"
			for ((i = 0; i < ${#B_BK[@]}; i++)); do [[ -n ${B_ERR[$i]} ]] && dl_wrap "$RE" "${B_BK[$i]}: ${B_ERR[$i]}"; done
			dl_wrap "$DI" "Without downloaded package lists some managers answer nothing."
			cta_mark
			dl_keys "F|download the lists"
		elif ((SHEET == 0)) && [[ -n $STALE ]]; then
			det_head "nothing pending"
			dl_wrap "$YE" "The package lists are old or missing (${STALE}), so there may be updates nobody knows of yet."
			cta_mark
			dl_keys "F|download the lists"
		elif ((SHEET == 0)); then
			det_head "up to date"
			dl_wrap "$GR" "Every package has the newest version its manager knows."
		elif ((SHEET == 1)); then
			det_head "nothing held"
			dl_wrap "$TX" "No package is held, pinned or locked: an upgrade takes them all."
		else
			det_head "no history"
			dl_wrap "$TX" "This package manager keeps no log, or only root may read it."
		fi
		return
	fi
	i=$GI
	case $SHEET in
	0)
		p_state "$i"
		det_head "${P_NAME[$i]}"
		det_state "$SC2" "$SS"
		det_field installed "${P_OLD[$i]:-unknown}"
		det_field available "${P_NEW[$i]:-unknown}"
		det_field via "${P_BK[$i]}"
		[[ -n ${P_SRC[$i]} ]] && det_long from "${P_SRC[$i]}"
		sensitive "${P_NAME[$i]}" && dl_wrap "$YE" "This machine's access depends on it: $SV."
		case $SS in
		held) dl_wrap "$DI" "It is on the held list and stays as it is. H takes it off." ;;
		"held back") dl_wrap "$DI" "Its manager leaves it out of an upgrade of everything (it conflicts with something, a staged rollout or a pin). u tries it alone; it never removes another package for it." ;;
		esac
		((NMARK)) && dl_wrap "$A" "$NMARK marked: u upgrades those."
		cta_mark
		dl_cta "$SC2" "$SS" "details"
		dl_keys "u|upgrade" "H|hold" "L|changelog" "U|upgrade all" "S|security only"
		;;
	1)
		det_head "${H_NAME[$i]}"
		det_state d "${H_HOW[$i]}"
		det_field version "${H_VER[$i]:-any}"
		det_field via "${H_BK[$i]}"
		dl_wrap "$TX" "An upgrade leaves it out, security updates included."
		cta_mark
		dl_cta d held "details"
		dl_keys "H|release"
		;;
	2)
		det_head "${T_WHEN[$i]}"
		det_state g "${T_ACT[$i]:-done}"
		det_field packages "${T_N[$i]}"
		det_field via "${T_BK[$i]}"
		det_long command "${T_CMD[$i]:-unknown}"
		if [[ -n ${T_PK[$i]} ]]; then
			det_sub packages
			w=${T_PK[$i]}
			while [[ -n $w ]]; do
				a+=("${w%%, *}")
				[[ $w == *", "* ]] || break
				w=${w#*, }
			done
			for w in "${a[@]}"; do dl_wrap "$TX" "$w" 1; done
		fi
		cta_mark
		dl_cta g "${T_ACT[$i]:-done}" "details"
		;;
	3)
		det_head "${Y_KEY[$i]}"
		det_state "${Y_CODE[$i]}" "${Y_VAL[$i]}"
		dl_wrap "$TX" "${Y_NOTE[$i]}"
		cta_mark
		prim_label
		dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" "$PRIM"
		dl_keys "F|download the lists" "d|remove orphans" "O|disk tool"
		;;
	esac
	det_trim "${1:-0}"
}

sheet_keys() {
	case $SHEET in
	0) KK=("u|upgrade" "U|all" "S|security" "H|hold" "L|changelog" "Space|mark" "F|get lists") ;;
	1) KK=("H|release" "U|upgrade all") ;;
	2) KK=("U|upgrade all") ;;
	3) KK=("F|get lists" "d|orphans" "O|disk") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${RE}●${R}${DI} security  ${R}${YE}●${R}${DI} update  ${R}${DI}○ held${R}"
		ST_P="  ● security  ● update  ○ held"
		;;
	*)
		ST_C="  ${DI}read from the managers' own records${R}"
		ST_P="  read from the managers' own records"
		;;
	esac
}

sheet_counts() {
	CNP="${COUNT} shown"
	((SHEET == 0)) && if [[ -n $SECU ]]; then CNP+="  ·  security unknown"; else CNP+="  ·  ${NSEC} security"; fi
	((NMARK)) && CNP+="  ·  ${NMARK} marked"
	return 0
}

header_right2() { # cols -> H2 / H2P
	local c=$DI
	if ((! LOADED)); then
		H2P=reading
	elif [[ -n $REBOOT ]]; then
		H2P="restart needed" c=$YE
	elif [[ -n $STALE ]]; then
		H2P="old package lists (F)" c=$YE
	else H2P="${B_BK[*]:-no package manager}"; fi
	H2="$c$H2P$R"
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((! LOADED)); then
		EMSG="reading…"
	elif ((SHEET == 0 && NERR)); then
		EMSG="no answer — see SYSTEM"
	elif ((SHEET == 0)) && [[ -n $STALE ]]; then
		EMSG="nothing pending, but the lists are old (F)"
	elif ((SHEET == 0)); then
		EMSG="everything is up to date"
	else EMSG="nothing here"; fi
}

on_return() { start_scan; }
render() { sheet_render; }

cmd_label() { # cmd… -> SHOWN, as the user would type it
	local w
	SHOWN=""
	case $1 in
	apt_names) shift && set -- as_root "${APT[@]}" --no-remove install --only-upgrade "$@" ;;
	zyp) shift && set -- as_root zypper -n "$@" ;;
	apt_lists) set -- as_root apt-get update ;;
	esac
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
		"${B}← →${R}${DI} / ${R}${B}1-4${R}      switch the sheet"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      details of the selection"
		"${B}/${R}              search · ${B}r${R} rescan"
		""
		"${A}upgrade${R}        ${B}u${R} selected or marked ${DI}·${R} ${B}U${R} all ${DI}·${R} ${B}S${R} security only"
		"${A}packages${R}       ${B}H${R} hold / release ${DI}·${R} ${B}L${R} changelog"
		"${A}lists${R}          ${B}F${R} download them (the only network step)"
		"${A}clean${R}          ${B}d${R} remove orphans ${DI}·${R} ${B}O${R} disk tool"
		"${A}marks${R}          ${B}Space${R} mark ${DI}·${R} ${B}a${R} mark all shown"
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
sensitive() { # package : 0 and SV, what of this machine depends on it
	case $1 in
	openssh* | dropbear*) SV="the SSH server" ;;
	linux-image* | linux-headers* | linux-modules* | linux-generic* | linux-virtual* | linux-lts | linux-lts-* | linux | linux-zen | linux-hardened | linux-virt | kernel | kernel.* | kernel-*) SV="the kernel" ;;
	systemd | systemd.* | systemd-* | openrc | init | init-system-helpers) SV="the init system" ;;
	sudo | sudo.* | doas) SV="administrator rights" ;;
	NetworkManager* | network-manager* | netplan* | ifupdown* | dhcpcd* | iproute2 | iproute.* | wireguard* | tailscale* | ufw* | firewalld* | nftables* | iptables*) SV="the network or the firewall" ;;
	*) return 1 ;;
	esac
}

say_list() { # name… : in columns that fit, 60 at most
	local w=0 n m=0 max=$((COLS - 6))
	((max > 100)) && max=100
	printf '   '
	for n; do
		((m == 60)) && break
		m=$((m + 1))
		if ((w + ${#n} + 1 > max && w)); then
			printf '\n   '
			w=0
		fi
		printf ' %s' "$n"
		w=$((w + ${#n} + 1))
	done
	(($# > 60)) && printf ' … and %s more' "$(($# - 60))"
	printf '\n\n'
}

ask_change() { # question name… : list them, name what could cut this session off, ask
	local q=$1 n s=" "
	shift
	(($#)) && say_list "$@"
	for n; do sensitive "$n" && [[ $s != *" $SV,"* ]] && s+="$SV, "; done
	s=${s# }
	s=${s%, }
	if [[ -n $s ]]; then
		printf '  %sThis touches %s.%s\n' "$YE" "$s" "$R"
		[[ -n ${SSH_CONNECTION:-} ]] && printf '  %sYou are connected over SSH: keep a second session open.%s\n' "$YE" "$R"
		printf '\n'
	fi
	[[ -n ${SSH_CONNECTION:-} && -n $s ]] && q+=" Over SSH, including $s."
	confirm_yes "  $q [y/N] "
}

# What the commands need to run without a question of their own: the yes was given
# here. Changed config files are kept (dpkg leaves the new one as .dpkg-dist).
APT=(env DEBIAN_FRONTEND=noninteractive UCF_FORCE_CONFFOLD=1 apt-get -y -o DPkg::Lock::Timeout=60
	-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

# apt marks a package that is named as installed by hand; it would never become an
# orphan. --no-remove: an upgrade that needs a removal stops with an error.
apt_names() { # name…
	local rc
	local -a auto=()
	read -r -d '' -a auto < <(apt-mark showauto "$@" 2>/dev/null)
	as_root "${APT[@]}" --no-remove install --only-upgrade "$@"
	rc=$?
	((${#auto[@]})) && { as_root apt-mark auto "${auto[@]}" >/dev/null || rc=1; }
	return "$rc"
}

# zypper: 102 = done, a restart is needed; 103 = it updated itself first, go on.
zyp() { # args…
	local rc
	as_root zypper -n "$@"
	rc=$?
	if ((rc == 103)); then
		as_root zypper -n "$@"
		rc=$?
	fi
	((rc == 102)) && printf '\n  %sIt is done, and a restart is needed.%s\n' "$YE" "$R" && rc=0
	return "$rc"
}

# apt says "done" when every download failed; the answer is in the text.
apt_lists() {
	as_root sh -c 'f=$(mktemp) || exit 1
LC_ALL=C apt-get -o APT::Update::Error-Mode=any update 2>&1 | tee "$f"
! grep -Eq "^(E:|Err:|W: (Failed to fetch|Some index files))" "$f"
r=$?
rm -f "$f"
exit $r'
}

installed_p() { # bk name : 0 yes, 1 no, 2 cannot say
	case $1 in
	apt) dpkg-query -W -f '${Status}\n' "$2" 2>/dev/null | grep -q ' installed$' ;;
	dnf | yum | zypper) rpm -q -- "$2" >/dev/null 2>&1 ;;
	apk) apk info -e "$2" >/dev/null 2>&1 ;;
	pacman) pacman -Qq -- "$2" >/dev/null 2>&1 ;;
	*) return 2 ;;
	esac
}

brew_root() { [[ $1 == brew && ${EUID:-1} == 0 ]] && UW="Homebrew refuses to run as root"; }

up_run() { # cmd… : run_shown -> URC (something failed), UOK (something worked)
	if run_shown "$@"; then UOK=1; else URC=1; fi
}

up_cmd() { # bk all|sec|names [name…] -> UC ; 1 and UW, why not
	local bk=$1 how=$2
	shift 2
	UC=() UW=""
	case $bk:$how in
	apt:all) UC=(as_root "${APT[@]}" --with-new-pkgs upgrade) ;;
	apt:*) UC=(apt_names "$@") ;;
	dnf:all | yum:all) UC=(as_root "$bk" -y upgrade) ;;
	dnf:sec | yum:sec) UC=(as_root "$bk" -y upgrade --security) ;;
	dnf:names | yum:names) UC=(as_root "$bk" -y upgrade "$@") ;;
	apk:all) UC=(as_root apk upgrade) ;;
	apk:names) UC=(as_root apk upgrade "$@") ;;
	pacman:all) UC=(as_root pacman -Su --noconfirm) ;;
	pacman:names) UW="Arch does not support upgrading single packages: U upgrades everything" ;;
	zypper:all) UC=(zyp update) ;;
	zypper:sec) UC=(zyp patch --category security) ;;
	zypper:names) UC=(zyp update "$@") ;;
	brew:all) UC=(env HOMEBREW_NO_AUTO_UPDATE=1 brew upgrade) ;;
	brew:names) UC=(env HOMEBREW_NO_AUTO_UPDATE=1 brew upgrade "$@") ;;
	winget:all) UC=(winget upgrade --all --include-unknown --accept-source-agreements --accept-package-agreements --disable-interactivity) ;;
	winget:names) UC=(winget upgrade --exact --id "$1" --include-unknown --accept-source-agreements --accept-package-agreements --disable-interactivity) ;;
	scoop:all) UC=(scoop update '*') ;;
	scoop:names) UC=(scoop update "$@") ;;
	choco:all) UC=(choco upgrade all -y) ;;
	choco:names) UC=(choco upgrade "$@" -y) ;;
	*:sec) UW="$bk does not say which updates are security updates" ;;
	esac
	brew_root "$bk" && UC=()
	((${#UC[@]}))
}

need_idle() { # 0 when a change can start
	action_busy && return 1
	if [[ -n $FX ]]; then
		toast "saved output is shown: nothing to change" "$YE"
		return 1
	fi
	((LOADED)) && return 0
	toast "still reading the package managers" "$YE"
	return 1
}

up_names() { # bk name… : upgrade these (open action screen) -> URC
	local bk=$1 n
	shift
	if [[ $bk == winget ]]; then # one id per call
		for n; do
			up_cmd winget names "$n"
			up_run "${UC[@]}"
		done
		return 0
	fi
	if ! up_cmd "$bk" names "$@"; then
		printf '  %s%s%s\n\n' "$YE" "$UW" "$R"
		URC=1
		return 0
	fi
	up_run "${UC[@]}"
}

up_close() { # what : the closing line of an upgrade
	if ((URC)); then
		cli_done 1
		if ((UOK)); then
			term_close "$1, but not everything worked (see above)" "$RE"
		else term_close "that did not work (see above)" "$RE"; fi
	else term_close "$1" "$GR"; fi
}

do_upgrade() { # u : the marked packages, or the selected one
	local i bk
	local -a pick=() all=() names=()
	((SHEET == 0)) || {
		not_here u "upgrading one package works on the pending sheet"
		return
	}
	need_idle || return
	if ((NMARK)); then
		for ((i = 0; i < ${#P_NAME[@]}; i++)); do [[ $MARKS == *" ${P_BK[$i]}:${P_NAME[$i]} "* ]] && pick+=("$i"); done
	elif sel_gi; then
		pick=("$GI")
	else return; fi
	for i in "${pick[@]}"; do
		if held_p "$i"; then
			toast "${P_NAME[$i]} is held: H releases it first" "$YE"
			return
		fi
		if [[ ${P_BK[$i]} == pacman ]]; then
			up_cmd pacman names
			toast "$UW" "$YE"
			return
		fi
		all+=("${P_NAME[$i]}")
	done
	term_open "Upgrade ${#all[@]} package$( ((${#all[@]} > 1)) && printf s)"
	if ! ask_change "Upgrade?" "${all[@]}"; then
		term_close "unchanged"
		return
	fi
	URC=0 UOK=0
	for bk in "${B_BK[@]}"; do
		names=()
		for i in "${pick[@]}"; do [[ ${P_BK[$i]} == "$bk" ]] && names+=("${P_NAME[$i]}"); done
		((${#names[@]})) && up_names "$bk" "${names[@]}"
	done
	((URC)) || MARKS=" "
	up_close "upgraded: ${#all[@]}"
}

do_all() { # U
	local i bk n
	local -a all=() bks=()
	need_idle || return
	for bk in ${B_BK[@]+"${B_BK[@]}"}; do
		n=0
		for ((i = 0; i < ${#P_NAME[@]}; i++)); do
			[[ ${P_BK[$i]} == "$bk" && ${P_FLAG[$i]} != kept ]] && ! held_p "$i" || continue
			all+=("${P_NAME[$i]}")
			n=1
		done
		((n)) && bks+=("$bk")
	done
	if ((! ${#all[@]})); then
		cli_same "nothing to upgrade"
		return
	fi
	term_open "Upgrade everything: ${#all[@]}"
	printf '  New packages that these need are installed with them.\n\n'
	if ! ask_change "Upgrade all ${#all[@]}?" "${all[@]}"; then
		term_close "unchanged"
		return
	fi
	URC=0 UOK=0
	for bk in "${bks[@]}"; do
		if up_cmd "$bk" all; then
			up_run "${UC[@]}"
		else
			printf '  %s%s%s\n\n' "$YE" "$UW" "$R"
			URC=1
		fi
	done
	((URC)) || MARKS=" "
	up_close "upgraded"
}

do_security() { # S
	local i bk
	local -a names=() bks=() mine=()
	need_idle || return
	for ((i = 0; i < ${#P_NAME[@]}; i++)); do
		[[ ${P_SEC[$i]} == 1 ]] && ! held_p "$i" || continue
		names+=("${P_NAME[$i]}")
		[[ " ${bks[*]:-} " == *" ${P_BK[$i]} "* ]] || bks+=("${P_BK[$i]}")
	done
	((NPATCH)) && bks+=(zypper)
	if ((! ${#bks[@]})) && [[ -n $SECU ]]; then
		toast "security updates are unknown: $SECU" "$RE"
		cli_done 1
		return
	elif ((! ${#bks[@]})); then
		for bk in ${B_BK[@]+"${B_BK[@]}"}; do case $bk in apt | dnf | yum | zypper) i=known ;; esac done
		if [[ $i == known ]]; then cli_same "no security update is pending"; else
			toast "${B_BK[*]:-no manager} does not say which updates are security updates" "$YE"
			cli_done 1
		fi
		return
	fi
	term_open "Security updates only"
	((NPATCH)) && printf '  %s security patches (zypper)\n\n' "$NPATCH"
	if ! ask_change "Install the security updates?" ${names[@]+"${names[@]}"}; then
		term_close "unchanged"
		return
	fi
	URC=0 UOK=0
	for bk in "${bks[@]}"; do
		mine=()
		for ((i = 0; i < ${#P_NAME[@]}; i++)); do [[ ${P_BK[$i]} == "$bk" && ${P_SEC[$i]} == 1 ]] && ! held_p "$i" && mine+=("${P_NAME[$i]}"); done
		up_cmd "$bk" sec ${mine[@]+"${mine[@]}"} && up_run "${UC[@]}"
	done
	up_close "security updates installed"
}

hold_cmd() { # bk on|off name -> UC ; 1 and UW
	UC=() UW=""
	case $1:$2 in
	apt:on) UC=(as_root apt-mark hold "$3") ;;
	apt:off) UC=(as_root apt-mark unhold "$3") ;;
	dnf:on | yum:on) UC=(as_root "$1" -y versionlock add "$3") ;;
	dnf:off | yum:off) UC=(as_root "$1" -y versionlock delete "$3") ;;
	zypper:on) UC=(as_root zypper -n addlock "$3") ;;
	zypper:off) UC=(as_root zypper -n removelock "$3") ;;
	brew:on) UC=(brew pin "$3") ;;
	brew:off) UC=(brew unpin "$3") ;;
	winget:on) UC=(winget pin add --exact --id "$3" --disable-interactivity) ;;
	winget:off) UC=(winget pin remove --exact --id "$3" --disable-interactivity) ;;
	scoop:on) UC=(scoop hold "$3") ;;
	scoop:off) UC=(scoop unhold "$3") ;;
	choco:on) UC=(choco pin add "-n=$3") ;;
	choco:off) UC=(choco pin remove "-n=$3") ;;
	apk:*) UW="apk has no hold: put NAME=VERSION in /etc/apk/world" ;;
	pacman:*) UW="pacman has no hold command: edit IgnorePkg in /etc/pacman.conf" ;;
	esac
	brew_root "$1" && UC=()
	((${#UC[@]}))
}

do_hold() { # H
	local bk n on=on
	((SHEET < 2)) || {
		not_here H "holding works on the pending and held sheets"
		return
	}
	need_idle || return
	sel_gi || return
	if ((SHEET == 1)); then
		bk=${H_BK[$GI]} n=${H_NAME[$GI]} on=off
	else
		bk=${P_BK[$GI]} n=${P_NAME[$GI]}
		held_p "$GI" && on=off
		[[ $bk == dnf || $bk == yum ]] && n=${n%.*}
	fi
	hold_name "$bk" "$n" "$on"
}

hold_name() { # bk name on|off
	if ! hold_cmd "$1" "$3" "$2"; then
		toast "$UW" "$YE"
		cli_done 1
		return
	fi
	# dnf and zypper lock any name and call it done: a typo would protect nothing.
	installed_p "$1" "$2"
	if (($? == 1)) && [[ $3 == on ]]; then
		toast "$2 is not installed ($1)" "$RE"
		cli_done 1
		return
	fi
	if [[ $3 == on ]]; then term_open "Hold $2"; else term_open "Release $2"; fi
	[[ $3 == on ]] && printf '  While it is held it gets no updates, security updates included.\n\n'
	if ! confirm_yes "  $([[ $3 == on ]] && printf Hold || printf Release) it? [y/N] "; then
		term_close "unchanged"
	elif run_shown "${UC[@]}"; then
		if [[ $3 == on ]]; then term_close "$2 is held" "$GR"; else term_close "$2 is released" "$GR"; fi
	else term_close "$2: that did not work" "$RE"; fi
}

do_refresh() { # F : the only step that downloads
	local bk
	need_idle || return
	term_open "Download the package lists"
	printf '  Nothing is installed or upgraded, only the lists of what exists.\n\n'
	[[ " ${B_BK[*]:-} " == *" pacman "* ]] && printf '  %sOn Arch, upgrade everything (U) before you install anything new afterwards.%s\n\n' "$YE" "$R"
	if ! confirm_yes "  Download them? [y/N] "; then
		term_close "unchanged"
		return
	fi
	URC=0 UOK=0
	for bk in ${B_BK[@]+"${B_BK[@]}"}; do
		if brew_root "$bk"; then
			printf '  %s%s%s\n\n' "$YE" "$UW" "$R"
			continue
		fi
		case $bk in
		apt) UC=(apt_lists) ;;
		dnf) UC=(as_root dnf makecache --refresh) ;;
		yum) UC=(as_root yum makecache) ;;
		apk) UC=(as_root apk update) ;;
		pacman) UC=(as_root pacman -Sy) ;;
		zypper) UC=(as_root zypper -n refresh) ;;
		brew) UC=(brew update) ;;
		winget) UC=(winget source update --disable-interactivity) ;;
		scoop) UC=(scoop update) ;;
		*) continue ;; # choco asks its source every time
		esac
		up_run "${UC[@]}"
	done
	up_close "package lists downloaded"
}

do_orphans() { # d
	local bk i
	local -a names=() mine=()
	need_idle || return
	names=(${O_NAME[@]+"${O_NAME[@]}"})
	if ((! ${#names[@]})); then
		toast "no orphans" "$GR"
		return
	fi
	term_open "Remove ${#names[@]} orphans"
	printf '  Installed as a dependency of something that is gone:\n\n'
	if ! ask_change "Remove them?" "${names[@]}"; then
		term_close "unchanged"
		return
	fi
	URC=0 UOK=0
	for bk in "${B_BK[@]}"; do
		mine=()
		for ((i = 0; i < ${#O_NAME[@]}; i++)); do [[ ${O_BK[$i]} == "$bk" ]] && mine+=("${O_NAME[$i]}"); done
		((${#mine[@]})) || continue
		case $bk in
		apt) UC=(as_root "${APT[@]}" autoremove) ;;
		dnf | yum) UC=(as_root "$bk" -y autoremove) ;;
		pacman) UC=(as_root pacman -R --noconfirm "${mine[@]}") ;; # exactly these
		zypper) UC=(as_root zypper -n remove "${mine[@]}") ;;
		brew) UC=(brew autoremove) ;;
		*) continue ;;
		esac
		if brew_root "$bk"; then
			printf '  %s%s%s\n\n' "$YE" "$UW" "$R"
			URC=1
			continue
		fi
		up_run "${UC[@]}"
	done
	up_close "orphans removed"
}

show_pkg() { # bk name info|log
	local n=$2
	case $1:$3 in
	apt:info) sh -c 'apt-cache policy "$1"; echo; apt-cache show --no-all-versions "$1"' sh "$n" ;;
	apt:log) apt-get changelog "$n" ;;
	dnf:info | yum:info) sh -c '"$1" -C -q info "$2"; echo; "$1" -C -q updateinfo info "$2" 2>/dev/null' sh "$1" "$n" ;;
	dnf:log | yum:log) "$1" -q changelog --upgrades "$n" 2>/dev/null || rpm -q --changelog "$n" ;;
	apk:info) sh -c 'apk policy "$1"; echo; apk info -a "$1"' sh "$n" ;;
	pacman:info) pacman -Si "$n" ;;
	pacman:log) pacman -Qc "$n" ;;
	zypper:info) zypper -n -q --no-refresh info "$n" ;;
	zypper:log) rpm -q --changelog "$n" ;;
	brew:info) env HOMEBREW_NO_AUTO_UPDATE=1 brew info "$n" ;;
	winget:*) winget show --exact --id "$n" --disable-interactivity ;;
	scoop:info) scoop info "$n" ;;
	choco:info) choco info "$n" ;;
	*) printf '%s keeps no changelog\n' "$1" ;;
	esac
}

do_info() { # info|log : Enter / L
	local bk n
	((SHEET < 2)) || {
		not_here L "changelogs are on the pending and held sheets"
		return
	}
	[[ -z $FX ]] || {
		toast "saved output is shown: no details" "$YE"
		return
	}
	sel_gi || return
	if ((SHEET)); then bk=${H_BK[$GI]} n=${H_NAME[$GI]}; else bk=${P_BK[$GI]} n=${P_NAME[$GI]}; fi
	term_open "$n"
	page show_pkg "$bk" "$n" "$1"
	term_close
}

show_run() { # history index
	local w=${T_PK[$1]}
	if [[ -z $w && -n ${T_ID[$1]} && -z $FX ]]; then
		as_root "${T_BK[$1]}" -C -q history info "${T_ID[$1]}"
		return
	fi
	printf '%s  %s\n%s\n\n' "${T_WHEN[$1]}" "${T_ACT[$1]}" "${T_CMD[$1]}"
	while [[ -n $w ]]; do
		printf '%s\n' "${w%%, *}"
		[[ $w == *", "* ]] || break
		w=${w#*, }
	done
}

activate() { # Enter / o / second click
	action_busy && return
	sel_gi || return
	case $SHEET in
	0 | 1) do_info info ;;
	2)
		local i=$GI
		term_open "${T_WHEN[$i]}"
		page show_run "$i"
		term_close
		;;
	3)
		case ${Y_KEY[$GI]} in
		*" lists") do_refresh ;;
		*" cache") sheet_open_tool disk ;;
		orphans) do_orphans ;;
		*) toast "${Y_NOTE[$GI]}" "$TX" ;;
		esac
		;;
	esac
}

toggle_mark() { # Space
	((SHEET == 0)) || {
		not_here Space "marking works on the pending sheet"
		return
	}
	sel_gi || return
	item_key 0 "$GI"
	if [[ $MARKS == *" $IK "* ]]; then MARKS=${MARKS/ $IK / }; else MARKS+="$IK "; fi
	move_sel 1
	build_list
}

mark_all() { # a : every shown row, or none when all are marked
	local k all=1
	((SHEET == 0)) || {
		not_here a "marking works on the pending sheet"
		return
	}
	for ((k = 0; k < COUNT; k++)); do
		item_key 0 "${F_IDX[$k]}"
		[[ $MARKS == *" $IK "* ]] || {
			all=0
			MARKS+="$IK "
		}
	done
	((all)) && MARKS=" "
	build_list
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) && case "$EV" in
	"KEY: ") toggle_mark ;;
	KEY:a) mark_all ;;
	KEY:u) do_upgrade ;;
	KEY:U) do_all ;;
	KEY:S) do_security ;;
	KEY:H) do_hold ;;
	KEY:F) do_refresh ;;
	KEY:L) do_info log ;;
	KEY:d) do_orphans ;;
	KEY:O) sheet_jump ;;
	KEY:r) action_busy || start_scan "rescanned" ;;
	esac
	return 0
}

# --- Without a terminal -----------------------------------------------------------
need_libs() { # flag
	[[ -n ${_PKGS_LIB_LOADED:-} && -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} ]] && return 0
	printf 'updates: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}

scan_now() {
	scan_apply <<EOT
$(scan_job)
EOT
}

cli_verb() { # one of tool.conf's verbs= (act_cli, lib/tui.sh)
	local v=$1 n=${2:-} bk="" i hit=-1
	if [[ $n == *:* && " apt dnf yum apk pacman zypper brew winget scoop choco " == *" ${n%%:*} "* ]]; then bk=${n%%:*} n=${n#*:}; fi
	scan_now
	SHEET=0
	build_list
	if ((! ${#B_BK[@]})); then
		cli_bad "no package manager found"
		return
	fi
	case $v in
	refresh) do_refresh ;;
	upgrade-all | upgrade-security)
		if ((NERR)); then # nothing pending is not the same as no answer
			for ((i = 0; i < ${#B_BK[@]}; i++)); do [[ -n ${B_ERR[$i]} ]] && toast "${B_BK[$i]} gave no answer: ${B_ERR[$i]}" "$RE"; done
			cli_done 1
			return
		fi
		;;
	esac
	case $v in
	upgrade-all) do_all ;;
	upgrade-security) do_security ;;
	upgrade)
		for ((i = 0; i < ${#P_NAME[@]}; i++)); do
			[[ -z $bk || $bk == "${P_BK[$i]}" ]] && [[ $n == "${P_NAME[$i]}" || $n == "${P_NAME[$i]%.*}" && ${P_BK[$i]} == [dy][nu][fm] ]] || continue
			hit=$i
			break
		done
		if ((hit < 0)); then
			for ((i = 0; i < ${#H_NAME[@]}; i++)); do # dnf and yum do not even list these
				[[ ${H_NAME[$i]} == "$n" || ${H_NAME[$i]} == "${n%.*}" ]] && [[ -z $bk || $bk == "${H_BK[$i]}" ]] || continue
				toast "$n is held: unhold it first" "$YE"
				cli_done 1
				return
			done
			for ((i = 0; i < ${#B_BK[@]}; i++)); do
				[[ -z $bk || $bk == "${B_BK[$i]}" ]] || continue
				if [[ -n ${B_ERR[$i]} ]]; then
					toast "${B_BK[$i]} gave no answer: ${B_ERR[$i]}" "$RE"
					cli_done 1
					return
				fi
				installed_p "${B_BK[$i]}" "$n"
				case $? in 1) ((hit == -1)) && hit=-2 ;; *) hit=-3 ;; esac
			done
			if ((hit == -2)); then
				toast "$n is not installed" "$RE"
				cli_done 1
			else cli_same "no update is pending for $n"; fi
		elif cli_sel "$hit"; then
			do_upgrade
			[[ $TOASTC == "$YE" ]] && ((! GATE_HIT && ! CLI_RAN)) && cli_done 1
		fi
		;;
	hold | unhold)
		for ((i = 0; i < ${#H_NAME[@]}; i++)); do
			[[ $n == "${H_NAME[$i]}" ]] && [[ -z $bk || $bk == "${H_BK[$i]}" ]] && hit=$i && bk=${H_BK[$i]}
		done
		if [[ $v == hold ]] && ((hit >= 0)); then
			cli_same "$n is held already"
		elif [[ $v == unhold ]] && ((hit < 0)); then
			cli_same "$n is not held"
		elif [[ $n == -* ]]; then
			cli_bad "\"$n\" is not a package name"
		elif [[ $v == hold ]]; then
			hold_name "${bk:-${B_BK[0]}}" "$n" on
		else hold_name "$bk" "$n" off; fi
		;;
	esac
}

tool_check() { # --check [NAME]… : lib/check.sh holds the contract
	local n i
	need_libs --check || return 3
	ck_begin updates "$@" || return "$CK_RC"
	scan_now
	n=${#P_NAME[@]}
	if ((! ${#B_BK[@]})); then
		ck_add unknown - "no package manager found"
	elif ((NERR == ${#B_BK[@]})); then
		ck_add unknown - "${B_BK[0]} gave no answer: ${B_ERR[0]}"
	else
		for ((i = 0; i < ${#B_BK[@]}; i++)); do [[ -n ${B_ERR[$i]} ]] && ck_add unknown "${B_BK[$i]}" "no answer: ${B_ERR[$i]}"; done
		if ((NSEC >= UPD_SEC_CRIT && UPD_SEC_CRIT)); then
			ck_add crit security "$NSEC security updates"
		elif ((NSEC)); then
			ck_add warn security "$NSEC security update$( ((NSEC > 1)) && printf s)"
		elif [[ -n $SECU ]]; then
			ck_add unknown security "$SECU"
		elif [[ " ${B_BK[*]} " == *" apt "* || " ${B_BK[*]} " == *" dnf "* || " ${B_BK[*]} " == *" yum "* || " ${B_BK[*]} " == *" zypper "* ]]; then
			ck_add ok security "none"
		else ck_add na security "${B_BK[*]} does not mark security updates"; fi
		if ((n >= UPD_WARN && UPD_WARN)); then ck_add warn pending "$n updates"; else ck_add ok pending "$n updates"; fi
		if [[ -n $REBOOT ]]; then ck_add warn reboot "$REBOOT"; elif [[ $RBS == 0 ]]; then ck_add ok reboot "no sign that one is needed"; else ck_add na reboot "this system does not say whether one is needed"; fi
		[[ -n $WARNS ]] && ck_add unknown pending "incomplete: $WARNS"
		if [[ $STALE == *never* ]]; then ck_add unknown lists "$STALE"; elif [[ -n $STALE ]]; then ck_add warn lists "$STALE"; else ck_add ok lists "recent"; fi
	fi
	ck_end
}

print_json() { # --list --json
	local i
	need_libs --json || return 1
	scan_now
	js_open updates
	i=$NSEC
	((NSEC == 0)) && [[ -n $SECU || ! " ${B_BK[*]:-} " =~ \ (apt|dnf|yum|zypper)\  ]] && i=""
	js_val security# "$i" restart_needed? "$RBS"
	js_table managers
	for ((i = 0; i < ${#B_BK[@]}; i++)); do js_row name "${B_BK[$i]}" lists "${B_AT[$i]}" error "${B_ERR[$i]}"; done
	js_table pending
	for ((i = 0; i < ${#P_NAME[@]}; i++)); do
		p_state "$i"
		js_row manager "${P_BK[$i]}" name "${P_NAME[$i]}" installed "${P_OLD[$i]}" available "${P_NEW[$i]}" state "$SS" source "${P_SRC[$i]}"
	done
	js_table held
	for ((i = 0; i < ${#H_NAME[@]}; i++)); do js_row manager "${H_BK[$i]}" name "${H_NAME[$i]}" version "${H_VER[$i]}" how "${H_HOW[$i]}"; done
	js_table history
	for ((i = 0; i < ${#T_BK[@]}; i++)); do js_row manager "${T_BK[$i]}" when "${T_WHEN[$i]}" action "${T_ACT[$i]}" packages# "${T_N[$i]}" command "${T_CMD[$i]}"; done
	js_table system
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do js_row name "${Y_KEY[$i]}" value "${Y_VAL[$i]}" note "${Y_NOTE[$i]}"; done
	js_close
}

print_plain() {
	local i
	need_libs --list || return 1
	printf '\n  %s %s\n' "UPDATE MANAGER" "$TOOLBOX_VERSION"
	scan_now
	if ((! ${#B_BK[@]})); then
		printf '  no package manager found\n\n'
		return 0
	fi
	printf '\n  PENDING (%s, %s security)\n' "${#P_NAME[@]}" "$([[ -n $SECU ]] && ((NSEC == 0)) && printf unknown || printf %s "$NSEC")"
	SHEET=0
	build_list
	for i in ${F_IDX[@]+"${F_IDX[@]}"}; do
		p_state "$i"
		printf '  %-9s %-40s %-26s %-26s %s\n' "$SS" "${P_NAME[$i]}" "${P_OLD[$i]:--}" "${P_NEW[$i]:--}" "${P_BK[$i]}"
	done
	printf '\n  HELD (%s)\n' "${#H_NAME[@]}"
	for ((i = 0; i < ${#H_NAME[@]}; i++)); do printf '  %-40s %-26s %s\n' "${H_NAME[$i]}" "${H_VER[$i]:--}" "${H_HOW[$i]}"; done
	printf '\n  HISTORY (the last 10)\n'
	for ((i = 0; i < ${#T_BK[@]} && i < 10; i++)); do printf '  %-20s %5s  %-20s %s\n' "${T_WHEN[$i]}" "${T_N[$i]}" "${T_ACT[$i]}" "${T_CMD[$i]}"; done
	printf '\n  SYSTEM\n'
	for ((i = 0; i < ${#Y_KEY[@]}; i++)); do printf '  %-16s %-12s %s\n' "${Y_KEY[$i]}" "${Y_VAL[$i]}" "${Y_NOTE[$i]}"; done
	printf '\n  %s\n\n' "Run ./cli.sh updates in a terminal for the interactive UI."
}

usage() { # header lines 5-19 without the leading "# " (no sed: two forks)
	local l n=0
	while IFS= read -r l; do
		n=$((n + 1))
		((n < 5)) && continue
		((n > 18)) && break
		[[ $l == \#* ]] && l=${l#\#} l=${l# }
		printf '%s\n' "$l"
	done <"$SELF"
	[[ -n ${_TUI_LIB_LOADED:-} ]] && cli_help
	return 0
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_PKGS_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'updates: missing shared libraries in %s\n' "$SCRIPT_DIR/../../lib" >&2
		printf 'updates: the TUI needs the toolbox root (lib/ two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="UPDATE MANAGER"
	TUI_DWG="UPD-022"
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
			act_cli updates "$@"
			exit $?
		fi
		printf 'updates: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
