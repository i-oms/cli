#!/usr/bin/env bash
# ============================================================================
#  USERS MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Accounts, groups, sudo rights, SSH keys and logins, with lockout guards.
#  Sheets 01 users  02 groups  03 keys  04 logins  05 sudo
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–5  a sheet
#         Enter  edit (users) · members (groups) · view (keys, logins, sudo)
#         i new (user / group / key / sudo rule)  e edit  d delete  n rename
#         t lock/unlock a user · key on/off   A sudo (admin) grant/revoke
#         K add an SSH key  P set password  W must change  E account expiry
#         v view  T check sudoers  L the auth log  S rescan as root
#         p system accounts   r refresh  / find  ? help  s settings
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Guards root, yourself, the last admin and your session's key are protected
#         a typed name confirms what cannot be checked (deletes, unknown keys)
#  Flags  -l / --list   plain tables (also without a TTY); --list --json: JSON
#         --check [NAME]  problems, exit 0-3 (docs/guide.md)  -h / --help  this
#  Env    USERS_BACKEND=linux|macos|windows  USERS_AUTHLOG=<auth log file>
#  Needs  root (sudo) for changes; an elevated Git Bash on Windows
#  Config settings.conf next to this script (saved by s)
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Users Manager needs bash."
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

# Shared TUI runtime and the network helpers (Windows elevation, net.exe),
# resolved from this script. --list needs lib/net.sh only on Windows.
TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
NT_LIB="${SCRIPT_DIR}/../../lib/net.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
UT_LIB="${SCRIPT_DIR}/../../lib/util.sh"
# shellcheck source=../../lib/util.sh
[[ -r $UT_LIB ]] && . "$UT_LIB"
CK_LIB="${SCRIPT_DIR}/../../lib/check.sh"
# shellcheck source=../../lib/check.sh
[[ -r $CK_LIB ]] && . "$CK_LIB"
# shellcheck source=../../lib/net.sh
[[ -r $NT_LIB ]] && . "$NT_LIB"
# Key-line parsing and fingerprints, calendar dates: dependency-free data
# libraries the scan (and so --list) uses.
SK_LIB="${SCRIPT_DIR}/../../lib/sshkeys.sh"
DT_LIB="${SCRIPT_DIR}/../../lib/dates.sh"
# shellcheck source=../../lib/sshkeys.sh
[[ -r $SK_LIB ]] && . "$SK_LIB"
# shellcheck source=../../lib/dates.sh
[[ -r $DT_LIB ]] && . "$DT_LIB"
WF_LIB="${SCRIPT_DIR}/../../lib/files.sh"
# shellcheck source=../../lib/files.sh
[[ -r $WF_LIB ]] && . "$WF_LIB"
US_BACKUPS="${SCRIPT_DIR}/backups" # lib/files.sh: a folder per key folder of root
# A lone copy of this folder has no lib/ (invariant 6): these one-line
# stand-ins keep --list running, reduced — no fingerprints or key sizes, no
# weak-RSA rule, expiry shown as raw epoch days, Windows group members split
# at spaces. The libraries above hold the real code.
[[ -n ${_SK_LIB_LOADED:-} ]] || sk_ktype() {
	case $1 in ssh-* | ecdsa-* | sk-*) return 0 ;; esac
	return 1
}
[[ -n ${_SK_LIB_LOADED:-} ]] || sk_ksplit() {
	KO=""
	read -r KT KB KC <<<"$1"
	sk_ktype "$KT" || {
		KO=$KT
		read -r KT KB KC <<<"$KB $KC"
	}
}
[[ -n ${_SK_LIB_LOADED:-} ]] || sk_kshort() { KS=${1#ssh-}; }
[[ -n ${_SK_LIB_LOADED:-} ]] || sk_kweak() {
	case $1 in ssh-dss | DSA) return 0 ;; esac
	return 2
}
[[ -n ${_SK_LIB_LOADED:-} ]] || sk_fp_batch() { SK_BITS=() SK_FPS=(); }
[[ -n ${_DT_LIB_LOADED:-} ]] || dt_to_iso() { DT="epoch+${1}d"; }
[[ -n ${_DT_LIB_LOADED:-} ]] || dt_from_iso() { return 1; }
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_net() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' net "$@"; }
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_win_cols() { awk '/^---/{o=1;next} /^The command/{o=0} o{sub(/\r$/,"");l=$0;r=l;c=1;while(length(r)>25){if(substr(r,24,2)!="  "){c=0;break};r=substr(r,26)};if(!c){sub(/[ \t]+$/,"",l);if(l!="")print l;next};while(l!=""){x=substr(l,1,25);l=substr(l,26);sub(/[ \t]+$/,"",x);if(x!="")print x}}'; }
[[ -n ${_NT_LIB_LOADED:-} ]] || nt_win_val() {
	local l
	WV=""
	while IFS= read -r l; do [[ $l == "$1 "* ]] && {
		read -r WV <<<"${l:29}"
		WV=${WV%$'\r'}
		return 0
	}; done <<<"$2"
	return 1
}

TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "${SCRIPT_DIR}/../.."
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_step() { :; }
[[ -n ${_TUI_LIB_LOADED:-} ]] || prog_total() { :; }

# --- State ------------------------------------------------------------------
SHEETS=5 # 0 users  1 groups  2 keys  3 logins  4 sudo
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
TUI_NAME="Users Manager"
SUBTITLE="accounts, groups, sudo, keys, logins"
SHEET_FULL=(USERS GROUPS KEYS LOGINS SUDO)
SHEET_ABBR=(USER GRP KEYS LOGN SUDO)
SHEET_COUNTED=(1 1 1 1 1)
COUNT=0
COLS=80
ROWS=24
DET_W=30
NAMEW=20
SHOW_AUX=0
PRIM="edit"
MARKS=" " # no multi-select in this tool
NMARK=0
F_MK=()

ST=pending # pending | ok | error
ST_ERR=""
LOADED=0
JOB="" # scan
BUSY_MSG=""
SCAN_DONE_MSG=""
ACT_OK=""
CNT=(0 0 0 0 0)
SUDO_SCAN=0 # S: the scan may read through sudo -n
SHOW_SYS=0  # p: system accounts too

# What the scan found (scan_apply)
UOS=""     # linux | macos | windows
TOOLSET="" # shadow | busybox | dscl | net | none
ME=""      # the effective user running the tool
OP=""      # the operator ($SUDO_USER when run through sudo)
IS_ROOT=0
HAS_SUDO=0
HAS_VISUDO=0
SHADOW_OK=0  # /etc/shadow could be read
SUDOERS_OK=0 # the sudoers files could be read
AUTHSRC=""   # where logins came from
UID_MIN=1000
TODAY=0      # days since the epoch
ADMIN=0      # Windows: elevated shell
ADMIN_GRP="" # sudo | wheel | admin | Administrators
SESS_FP=""   # the key fingerprint the current SSH session used
SESS_USER=""
NOTES=() # scan-level warnings

# Users
U_NAME=() U_UID=() U_GID=() U_GECOS=() U_HOME=() U_SHELL=() U_HOMEOK=()
U_PW=() U_LASTCHG=() U_MIN=() U_MAX=() U_EXP=() U_WIN=()
U_STATE=() U_CODE=() U_HUMAN=() U_SUDO=() U_LIM=() U_NOPW=() U_GROUPS=() U_KEYS=()
U_WEAK=() U_OFF=() U_LAST=() U_PWTXT=() U_EXPTXT=() U_SSH=() U_ADMIN=()
# Groups
G_NAME=() G_GID=() G_MEM=() G_PRIM=() G_SUDO=()
# Keys (one row per authorized_keys line)
K_USER=() K_FILE=() K_LINE=() K_OFF=() K_OPTS=() K_TYPE=() K_BITS=() K_FP=()
K_CMT=() K_RAW=() K_B64=()
# Logins: fail rows first (by count), then successful logins
L_KIND=() L_USER=() L_FROM=() L_WHEN=() L_N=() L_EXTRA=()
# Sudoers rows
R_FILE=() R_LINE=() R_KIND=() R_WHO=() R_NOPW=() R_TEXT=()
# sshd policy
H_KEY=() H_VAL=()

F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=()
DL=()
L=()
TAB_HITS=()
TAB_Y=4
LIST_TOP=6
LIST_BOTTOM=21

# --- Small helpers (tool-local: --list runs without lib/tui.sh) -------------
us_os() { # -> UOS
	UOS=${USERS_BACKEND:-}
	case $UOS in linux | macos | windows) return 0 ;; esac
	case ${OSTYPE:-} in
	msys* | cygwin* | win32*) UOS=windows ;;
	darwin*) UOS=macos ;;
	*) UOS=linux ;;
	esac
}

us_win() { [[ $UOS == windows ]]; }

us_rd() { # file : print it; through sudo -n when unreadable and S was used
	if [[ -r $1 ]]; then
		cat -- "$1" 2>/dev/null
	elif ((SUDO_SCAN)) && command -v sudo >/dev/null 2>&1; then
		sudo -n cat -- "$1" 2>/dev/null
	else
		return 1
	fi
}

# --- Scan (background job; --list runs it in the foreground) ----------------
# Output lines, `|`-separated (a `|` inside a value becomes `!`):
#   O|os|toolset|me|operator|euid|sudo|visudo|shadow_ok|sudoers_ok|authsrc|uid_min|today|admin
#   U|name|uid|gid|gecos|home|shell|homeok|pw|lastchg|min|max|expire|win
#   G|name|gid|members(comma)
#   K|user|file|line|off|options|type|bits|fp|comment|b64
#   R|file|line|kind|who|nopasswd|text
#   H|sshd keyword|value
#   A|user|from|port|method|fp|when        accepted logins (auth log)
#   W|user|tty|from|when                   logins (wtmp: last)
#   X|from|count|users|when                failed attempts per source
#   S|fp|user                              the current SSH session's key
#   N|note
scan_job() {
	prog_total 2
	us_os
	prog_step
	case $UOS in
	windows) us_scan_win ;;
	macos) us_scan_unix macos ;;
	*) us_scan_unix linux ;;
	esac
	prog_step
	return 0
}

us_clean() { # var value : value with | and CR removed
	local v=${2//|/!}
	printf -v "$1" '%s' "${v//$'\r'/}"
}

us_scan_unix() { # linux | macos
	local os=$1 me op euid=${EUID:-0} ts=none sb=0 vs=0 sok=0 rok=0 src="" umin=1000 today
	local line f n p u i ok tmp tok k v ak="" admin=""
	me=$(id -un 2>/dev/null)
	op=${SUDO_USER:-$me}
	[[ -n $op ]] || op=${USER:-?}
	command -v sudo >/dev/null 2>&1 && sb=1
	command -v visudo >/dev/null 2>&1 && vs=1
	if [[ $os == macos ]]; then
		ts=dscl umin=500 admin=admin
	elif command -v useradd >/dev/null 2>&1; then
		ts=shadow
	elif command -v adduser >/dev/null 2>&1; then
		ts=busybox
	fi
	today=$((${EPOCHSECONDS:-$(date +%s)} / 86400))
	if [[ $os == linux && -r /etc/login.defs ]]; then
		while read -r k v _; do
			[[ $k == UID_MIN && $v =~ ^[0-9]+$ ]] && umin=$v
		done </etc/login.defs
	fi

	# Accounts and groups.
	local -a pw_n=() pw_u=() pw_g=() pw_c=() pw_h=() pw_s=()
	local passwd_txt group_txt shadow_txt=""
	if [[ $os == macos ]]; then
		passwd_txt=$(us_mac_users)
		group_txt=$(us_mac_groups)
		us_mac_disabled
	else
		if command -v getent >/dev/null 2>&1; then
			passwd_txt=$(getent passwd 2>/dev/null)
			group_txt=$(getent group 2>/dev/null)
		fi
		# $(<f) needs no fork on bash 5.2+ ($(cat f) always forks twice)
		[[ -n $passwd_txt || ! -r /etc/passwd ]] || passwd_txt=$(</etc/passwd)
		[[ -n $group_txt || ! -r /etc/group ]] || group_txt=$(</etc/group)
		shadow_txt=$(us_rd /etc/shadow) && [[ -n $shadow_txt ]] && sok=1
	fi
	if [[ -z $admin ]]; then
		for k in sudo wheel admin; do
			case $'\n'$group_txt in *$'\n'"$k:"*)
				admin=$k
				break
				;;
			esac
		done
	fi

	# Sudoers: the main file and its drop-ins.
	local -a sfiles=() stexts=()
	if v=$(us_rd /etc/sudoers) && [[ -n $v ]]; then
		rok=1
		sfiles+=(/etc/sudoers)
		stexts+=("$v")
		local -a dl=()
		if [[ -r /etc/sudoers.d && -x /etc/sudoers.d ]]; then
			for f in /etc/sudoers.d/*; do [[ -f $f ]] && dl+=("$f"); done
		elif ((SUDO_SCAN && sb)); then
			while IFS= read -r f; do [[ -n $f ]] && dl+=("$f"); done < <(sudo -n sh -c 'for f in /etc/sudoers.d/*; do [ -f "$f" ] && printf "%s\n" "$f"; done' 2>/dev/null)
		fi
		for f in ${dl[@]+"${dl[@]}"}; do
			# sudo skips drop-ins with a dot or ending in ~ (sudoers(5)).
			case ${f##*/} in *.* | *~) continue ;; esac
			v=$(us_rd "$f") || continue
			sfiles+=("$f")
			stexts+=("$v")
		done
	fi
	printf 'O|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$os" "$ts" "$me" "$op" "$euid" "$sb" "$vs" \
		"$sok" "$rok" "" "$umin" "$today" "$admin"

	# sshd policy (the first value wins, as in sshd; Match blocks end it).
	local sconf="" akf=".ssh/authorized_keys .ssh/authorized_keys2"
	for f in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
		[[ -r $f ]] && sconf+=$(<"$f")$'\n'
	done
	local seen=" "
	while IFS= read -r line; do
		line=${line%$'\r'}
		line=${line#"${line%%[![:space:]]*}"}
		[[ -z $line || $line == \#* ]] && continue
		k=${line%%[[:space:]=]*}
		v=${line#"$k"}
		v=${v#"${v%%[![:space:]=]*}"}
		case $k in [Mm]atch) break ;; esac
		case $k in
		[Pp]ermit[Rr]oot[Ll]ogin | [Pp]assword[Aa]uthentication | [Pp]ubkey[Aa]uthentication | \
			[Aa]llow[Uu]sers | [Aa]llow[Gg]roups | [Dd]eny[Uu]sers | [Dd]eny[Gg]roups | [Aa]uthorized[Kk]eys[Ff]ile)
			case $seen in *" $k "*) continue ;; esac
			seen+="$k "
			us_clean v "$v"
			printf 'H|%s|%s\n' "$k" "$v"
			case $k in [Aa]uthorized[Kk]eys[Ff]ile) akf=$v ;; esac
			;;
		esac
	done <<<"$sconf"

	# Users: passwd + shadow.
	local -a sh_n=() sh_v=()
	if ((sok)); then
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ -n $line ]] || continue
			sh_n+=("${line%%:*}")
			sh_v+=("${line#*:}")
		done <<<"$shadow_txt"
	fi
	local nm pwx uid gid gec home shl rest hk sp lc mn mx ex
	local -a keyfiles=() keyusers=()
	while IFS= read -r line; do
		line=${line%$'\r'}
		[[ -n $line && $line != \#* ]] || continue
		IFS=: read -r nm pwx uid gid gec home shl <<<"$line"
		[[ -n $nm ]] || continue
		sp="?" lc="" mn="" mx="" ex=""
		if ((sok)); then
			sp=""
			for ((i = 0; i < ${#sh_n[@]}; i++)); do
				if [[ ${sh_n[$i]} == "$nm" ]]; then
					IFS=: read -r sp lc mn mx _ _ ex _ <<<"${sh_v[$i]}"
					break
				fi
			done
		elif [[ $os == macos ]]; then
			sp="mac"
			[[ $MAC_OFF == *" $nm "* ]] && sp="mac-off"
		fi
		hk=0
		[[ -d $home ]] && hk=1
		us_clean gec "$gec"
		us_clean sp "$sp"
		printf 'U|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|\n' "$nm" "$uid" "$gid" "$gec" "$home" "$shl" "$hk" \
			"$sp" "$lc" "$mn" "$mx" "$ex"
		# Key files: root and the human accounts (system accounts rarely have one).
		if [[ $uid == 0 ]] || { [[ $uid =~ ^[0-9]+$ ]] && ((uid >= umin && uid != 65534)); }; then
			for tok in $akf; do
				[[ $tok == none ]] && continue
				tok=${tok//%%/$'\001'}
				tok=${tok//%h/$home}
				tok=${tok//%u/$nm}
				tok=${tok//%U/$uid}
				tok=${tok//$'\001'/%}
				[[ $tok == /* ]] || tok="$home/$tok"
				keyfiles+=("$tok")
				keyusers+=("$nm")
			done
		fi
	done <<<"$passwd_txt"

	# Groups.
	local gn gx gi gm
	while IFS= read -r line; do
		line=${line%$'\r'}
		[[ -n $line && $line != \#* ]] || continue
		IFS=: read -r gn gx gi gm <<<"$line"
		[[ -n $gn ]] || continue
		printf 'G|%s|%s|%s\n' "$gn" "$gi" "$gm"
	done <<<"$group_txt"

	# Sudoers rows: continuation lines joined, comments skipped.
	local fi_ ln start text who kind np
	for ((fi_ = 0; fi_ < ${#sfiles[@]}; fi_++)); do
		ln=0 text="" start=0
		while IFS= read -r line || [[ -n $line ]]; do
			ln=$((ln + 1))
			line=${line%$'\r'}
			if [[ -n $text ]]; then
				text+=" ${line#"${line%%[![:space:]]*}"}"
			else
				line=${line#"${line%%[![:space:]]*}"}
				[[ -z $line ]] && continue
				case $line in
				'#include'* | '#includedir'* | @include*) ;;
				\#*) continue ;;
				esac
				text=$line start=$ln
			fi
			if [[ $text == *\\ ]]; then
				text=${text%\\}
				continue
			fi
			case $text in
			'#include'* | @include*) kind=include who="" ;;
			Defaults*) kind=defaults who="" ;;
			User_Alias* | Runas_Alias* | Host_Alias* | Cmnd_Alias*) kind=alias who=${text%%[[:space:]]*} ;;
			*)
				kind=rule
				us_who_of "$text"
				who=$WHO
				;;
			esac
			np=0
			[[ $text == *NOPASSWD* ]] && np=1
			us_clean text "$text"
			printf 'R|%s|%s|%s|%s|%s|%s\n' "${sfiles[$fi_]}" "$start" "$kind" "${who//|/!}" "$np" "$text"
			text=""
		done <<<"${stexts[$fi_]}"
	done

	# authorized_keys: what we can read directly, the rest in one sudo -n call.
	local dump="" need=()
	for ((i = 0; i < ${#keyfiles[@]}; i++)); do
		f=${keyfiles[$i]}
		if [[ -r $f ]]; then
			dump+="@@${keyusers[$i]}@@$f"$'\n'$(<"$f")$'\n'
		elif ((SUDO_SCAN && sb)); then
			need+=("${keyusers[$i]}" "$f")
		fi
	done
	if ((${#need[@]})); then
		dump+=$(sudo -n sh -c 'while [ $# -gt 1 ]; do if [ -r "$2" ]; then printf "@@%s@@%s\n" "$1" "$2"; cat "$2"; printf "\n"; fi; shift 2; done' sh "${need[@]}" 2>/dev/null)$'\n'
	fi
	us_keys_emit "$dump"

	# Logins: wtmp (last), the auth log (accepted, failed, this session's key).
	us_logins "$os"
	return 0
}

us_keys_emit() { # dump ("@@user@@file" headers, then the file) -> K lines
	local dump=$1 line user="" file="" ln=0 off raw n i tmp
	local -a ku=() kf=() kl=() ko=() kopt=() kt=() kb=() kc=() kr=()
	while IFS= read -r line; do
		line=${line%$'\r'}
		if [[ $line == @@*@@* ]]; then
			line=${line#@@}
			user=${line%%@@*}
			file=${line#*@@}
			ln=0
			continue
		fi
		ln=$((ln + 1))
		[[ -n $file ]] || continue
		raw=$line
		off=0
		if [[ $line == '#~ '* ]]; then
			off=1
			line=${line#'#~ '}
		fi
		[[ -z ${line//[[:space:]]/} || $line == \#* ]] && continue
		sk_ksplit "$line"
		sk_ktype "$KT" || continue
		ku+=("$user") kf+=("$file") kl+=("$ln") ko+=("$off") kopt+=("$KO")
		kt+=("$KT") kb+=("$KB") kc+=("$KC") kr+=("$raw")
	done <<<"$dump"
	n=${#ku[@]}
	((n)) || return 0
	# Fingerprints: one ssh-keygen for every key; per key only on a mismatch
	# (lib/sshkeys.sh).
	local -a bits=() fps=()
	if command -v ssh-keygen >/dev/null 2>&1; then
		tmp=$(mktemp "${TMPDIR:-/tmp}/us-keys.XXXXXX" 2>/dev/null) || tmp=""
		if [[ -n $tmp ]]; then
			: >"$tmp"
			for ((i = 0; i < n; i++)); do printf '%s %s\n' "${kt[$i]}" "${kb[$i]}" >>"$tmp"; done
			sk_fp_batch "$tmp" "$n"
			bits=(${SK_BITS[@]+"${SK_BITS[@]}"})
			fps=(${SK_FPS[@]+"${SK_FPS[@]}"})
			rm -f -- "$tmp"
		fi
	fi
	local o c r
	for ((i = 0; i < n; i++)); do
		us_clean o "${kopt[$i]}"
		us_clean c "${kc[$i]}"
		us_clean r "${kr[$i]}"
		printf 'K|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "${ku[$i]}" "${kf[$i]}" "${kl[$i]}" "${ko[$i]}" "$o" \
			"${kt[$i]}" "${bits[$i]:-}" "${fps[$i]:-}" "$c" "${kb[$i]}" "$r"
	done
}

US_MAC_PRED='process BEGINSWITH "sshd"' # sshd, and sshd-session since OpenSSH 9.8
us_logins() {                           # linux | macos
	local line u t from when src="" log="" tmp i n=0
	# Successful sessions from wtmp.
	if command -v last >/dev/null 2>&1; then
		while IFS= read -r line; do
			line=${line%$'\r'}
			case $line in "" | wtmp* | btmp* | reboot* | shutdown* | *"begins "*) continue ;; esac
			read -r u t from when <<<"$line"
			[[ -n $u && -n $t ]] || continue
			# A local login has no address: the "from" word is the weekday.
			case $from in Mon | Tue | Wed | Thu | Fri | Sat | Sun)
				when="$from $when"
				from=local
				;;
			esac
			us_clean when "$when"
			us_clean from "$from"
			printf 'W|%s|%s|%s|%s\n' "${u//|/!}" "${t//|/!}" "$from" "$when"
			n=$((n + 1))
			((n >= 60)) && break
		done < <({ last -w || last -W || last; } 2>/dev/null | head -n 200) # -w, busybox -W: addresses are not cut
	fi
	# The auth log: an override, the usual files, else sshd's journal.
	if [[ -n ${USERS_AUTHLOG:-} ]]; then
		src=$USERS_AUTHLOG
	else
		for f in /var/log/auth.log /var/log/secure; do
			if [[ -e $f ]]; then
				src=$f
				break
			fi
		done
	fi
	if [[ -n $src ]]; then
		log=$(us_rd "$src" | tail -n 20000)
	elif [[ $1 == macos ]]; then
		# macOS has no auth log; the unified log answers, but slowly, so only
		# on S. "2026-12-18 10:00:00.123+0100 host sshd[1]: …" gets an ISO
		# first word, as the parser below expects.
		src=unified
		if ((SUDO_SCAN)) && command -v sudo >/dev/null 2>&1; then
			log=$(sudo -n log show --last 1d --style syslog --predicate "$US_MAC_PRED" 2>/dev/null |
				sed 's/^\([0-9][0-9-]*\) \([0-9:]*\)[^ ]*/\1T\2/' | tail -n 20000)
		fi
	elif command -v journalctl >/dev/null 2>&1; then
		src=journal
		if ((SUDO_SCAN)) && command -v sudo >/dev/null 2>&1; then
			log=$(sudo -n journalctl -q --no-pager -o short -n 20000 _COMM=sshd 2>/dev/null)
		else
			log=$(journalctl -q --no-pager -o short -n 20000 _COMM=sshd 2>/dev/null)
		fi
	fi
	[[ -n $src ]] && printf 'N|src:%s\n' "$src"
	[[ -n $log ]] || return 0
	tmp=$(printf '%s\n' "$log" | awk '
function after(s, key,   i) { i = index(s, key); if (!i) return ""; return substr(s, i + length(key)) }
function word(s,   i) { sub(/^ +/, "", s); i = index(s, " "); return i ? substr(s, 1, i - 1) : s }
function clean(s) { gsub(/\|/, "!", s); return s }
{
	when = $1 " " $2 " " $3
	if ($1 ~ /^[0-9][0-9][0-9][0-9]-/) when = substr($1, 1, 19)
}
/Accepted / && / for / && / from / {
	r = after($0, "Accepted "); m = word(r); r = after(r, " for "); u = word(r)
	r = after(r, " from "); ip = word(r); r = after(r, " port "); pt = word(r)
	fp = ""; if (index($0, "SHA256:")) fp = "SHA256:" word(after($0, "SHA256:"))
	print "A|" clean(u) "|" clean(ip) "|" clean(pt) "|" clean(m) "|" clean(fp) "|" when
	next
}
/Failed (password|publickey|keyboard-interactive\/pam) for / {
	r = after($0, " for "); if (substr(r, 1, 13) == "invalid user ") r = substr(r, 14)
	u = word(r); r = after(r, " from "); ip = word(r)
	if (ip == "") next
	n[ip]++; last[ip] = when
	if (index(us[ip], " " u " ") == 0) { us[ip] = us[ip] " " u " "; nu[ip]++ }
	next
}
END {
	for (ip in n) {
		s = us[ip]; gsub(/^ +| +$/, "", s); gsub(/  +/, " ", s)
		print "X|" clean(ip) "|" n[ip] "|" clean(s) "|" last[ip]
	}
}')
	printf '%s\n' "$tmp" | grep '^A|' | tail -n 60
	printf '%s\n' "$tmp" | grep '^X|' | sort -t'|' -k3,3nr | head -n 100
	# Which key did this session log in with? (client address and port)
	if [[ -n ${SSH_CONNECTION:-} ]]; then
		local cip cpt a b c d e g
		read -r cip cpt _ <<<"$SSH_CONNECTION"
		while IFS='|' read -r _ a b c d e g; do
			if [[ $b == "$cip" && $c == "$cpt" && -n $e ]]; then
				printf 'S|%s|%s\n' "$e" "$a"
			fi
		done < <(printf '%s\n' "$tmp" | grep '^A|')
	fi
	return 0
}

us_mac_users() { # dscacheutil -> passwd-format lines
	local line k v nm="" uid="" gid="" dir="" sh="" gc=""
	while IFS= read -r line; do
		line=${line%$'\r'}
		if [[ -z $line ]]; then
			[[ -n $nm ]] && printf '%s:*:%s:%s:%s:%s:%s\n' "$nm" "$uid" "$gid" "$gc" "$dir" "$sh"
			nm="" uid="" gid="" dir="" sh="" gc=""
			continue
		fi
		k=${line%%:*}
		v=${line#*: }
		case $k in name) nm=$v ;; uid) uid=$v ;; gid) gid=$v ;; dir) dir=$v ;; shell) sh=$v ;; gecos) gc=${v//:/ } ;; esac
	done < <(
		dscacheutil -q user 2>/dev/null
		printf '\n'
	)
}

# `pwpolicy -disableuser` puts ";DisabledUser;" in front of the account's
# AuthenticationAuthority values; -enableuser takes it out. One dscl call
# answers for every account (a pwpolicy call each would cost a fork each).
# dscl prints "Attr: value", or "Attr:" with the values on indented lines,
# and a "-" line between records.
MAC_OFF=" " # " name name " : disabled macOS accounts
us_mac_disabled() {
	local line nm="" off=0 attr=""
	MAC_OFF=" "
	while IFS= read -r line; do
		line=${line%$'\r'}
		if [[ $line == - ]]; then
			((off)) && [[ -n $nm ]] && MAC_OFF+="$nm "
			nm="" off=0 attr=""
			continue
		fi
		if [[ $line == [!\ ]*:* ]]; then
			attr=${line%%:*}
			line=${line#*:}
		fi
		line=${line#"${line%%[! ]*}"}
		case $attr in
		RecordName) [[ -z $nm && -n $line ]] && nm=${line%% *} ;;
		AuthenticationAuthority) [[ $line == *';DisabledUser;'* ]] && off=1 ;;
		esac
	done < <(
		dscl . -readall /Users RecordName AuthenticationAuthority 2>/dev/null
		printf -- '-\n'
	)
}

us_mac_groups() { # dscacheutil -> group-format lines
	local line k v nm="" gid="" us=""
	while IFS= read -r line; do
		line=${line%$'\r'}
		if [[ -z $line ]]; then
			[[ -n $nm ]] && printf '%s:*:%s:%s\n' "$nm" "$gid" "$us"
			nm="" gid="" us=""
			continue
		fi
		k=${line%%:*}
		v=${line#*: }
		case $k in name) nm=$v ;; gid) gid=$v ;; users) us=${v// /,} ;; esac
	done < <(
		dscacheutil -q group 2>/dev/null
		printf '\n'
	)
}

# One PowerShell process answers the whole Windows scan. Starting a process
# is the slow part on Windows (from 0.05 s to over half a second each, with
# an antivirus watching), and the `net` way needs one `net user NAME` /
# `net localgroup NAME` per account and per group — two processes each,
# since net.exe starts net1.exe. Lines: U|name|active|full name|password
# set|password expires|last logon|account expires, G|group|a,b,c, X|group
# (members not readable this way: asked through net), E|what on a failure,
# Z|ok last. Dates are written like net's (short date + long time), "Never"
# when unset. `-Command -` reads one statement per line.
IFS= read -r -d '' US_PS <<'EOF' || :
$ErrorActionPreference = 'Stop'
function D($x) { if ($x) { $x.ToString('d') + ' ' + $x.ToString('T') } else { 'Never' } }
try { Get-LocalUser | Sort-Object Name | ForEach-Object { 'U|' + $_.Name + '|' + $(if ($_.Enabled) { 'Yes' } else { 'No' }) + '|' + ('' + $_.FullName).Replace('|', '!') + '|' + (D $_.PasswordLastSet) + '|' + (D $_.PasswordExpires) + '|' + (D $_.LastLogon) + '|' + (D $_.AccountExpires) } } catch { 'E|users' }
$pc = $env:COMPUTERNAME + '\'
try { $gs = @(Get-LocalGroup | Sort-Object Name) } catch { $gs = @(); 'E|groups' }
foreach ($x in $gs) { $g = $x.Name; try { $m = @(Get-LocalGroupMember -Name $g | ForEach-Object { $n = '' + $_.Name; if ($n.StartsWith($pc, [StringComparison]::OrdinalIgnoreCase)) { $n.Substring($pc.Length) } else { $n } }); 'G|' + $g + '|' + ($m -join ',') } catch { 'X|' + $g } }
'Z|ok'
EOF

us_win_ps() {                                 # dir -> dir/ps; 0 when PowerShell answered completely
	[[ ${USERS_WIN_SCAN:-} != net ]] || return 1 # USERS_WIN_SCAN=net: tests with a stub `net`
	case ${OSTYPE:-} in msys* | cygwin* | win32*) ;; *) return 1 ;; esac
	command -v powershell.exe >/dev/null 2>&1 || return 1
	printf '%s' "$US_PS" >"$1/q" || return 1
	powershell.exe -NoProfile -NonInteractive -Command - <"$1/q" >"$1/ps" 2>/dev/null
	local l end=""
	while IFS= read -r l; do
		l=${l%$'\r'}
		[[ $l == E\|* ]] && return 1
		[[ -n $l ]] && end=$l
	done <"$1/ps"
	[[ $end == "Z|ok" ]]
}

# Windows: PowerShell's LocalAccounts cmdlets, else net user / net localgroup
# (English output; see the limitations).
us_scan_win() {
	local me=${USERNAME:-${USER:-?}} adm=0 d n i t names=() groups=() gmem=() gok=() line
	if declare -F nt_is_admin >/dev/null && nt_is_admin; then adm=1; fi
	printf 'O|windows|net|%s|%s|1|0|0|0|1|windows|1000|0|Administrators|%s\n' "$me" "$me" "$adm"
	d=$(mktemp -d "${TMPDIR:-/tmp}/us-win.XXXXXX" 2>/dev/null) || return 0
	local txt act full cmt pls pexp last aexp grp nm g
	if us_win_ps "$d"; then
		while IFS= read -r line; do
			line=${line%$'\r'}
			IFS='|' read -r t nm act full pls pexp last aexp <<<"$line"
			case $t in
			U)
				us_clean full "$full"
				printf 'U|%s|-|-|%s|%s|-|1|win|||||%s\n' "$nm" "$full" "C:/Users/$nm" \
					"active=$act;pwset=$pls;pwexp=$pexp;last=$last;exp=$aexp"
				;;
			G) groups+=("$nm") gmem+=("$act") gok+=(1) ;;
			X) # members through net, in parallel with the other such groups
				nt_net localgroup "$nm" >"$d/g.${#groups[@]}" 2>/dev/null &
				groups+=("$nm") gmem+=("") gok+=(0)
				;;
			esac
		done <"$d/ps"
		wait
	else
		while IFS= read -r n; do names+=("$n"); done < <(nt_net user 2>/dev/null | nt_win_cols)
		while IFS= read -r line; do
			line=${line%$'\r'}
			[[ $line == \** ]] && groups+=("${line#\*}")
		done < <(nt_net localgroup 2>/dev/null)
		# One net call per user and per group, in parallel.
		for ((i = 0; i < ${#names[@]}; i++)); do nt_net user "${names[$i]}" >"$d/u.$i" 2>/dev/null & done
		for ((i = 0; i < ${#groups[@]}; i++)); do nt_net localgroup "${groups[$i]}" >"$d/g.$i" 2>/dev/null & done
		wait
		for ((i = 0; i < ${#names[@]}; i++)); do
			txt=""
			[[ -r $d/u.$i ]] && txt=$(<"$d/u.$i")
			nm=${names[$i]}
			nt_win_val "Account active" "$txt" && act=$WV || act="?"
			nt_win_val "Full Name" "$txt" && full=$WV || full=""
			nt_win_val "Password last set" "$txt" && pls=$WV || pls=""
			nt_win_val "Password expires" "$txt" && pexp=$WV || pexp=""
			nt_win_val "Last logon" "$txt" && last=$WV || last=""
			nt_win_val "Account expires" "$txt" && aexp=$WV || aexp=""
			us_clean full "$full"
			printf 'U|%s|-|-|%s|%s|-|1|win|||||%s\n' "$nm" "$full" "C:/Users/$nm" \
				"active=$act;pwset=$pls;pwexp=$pexp;last=$last;exp=$aexp"
		done
	fi
	for ((i = 0; i < ${#groups[@]}; i++)); do
		g=${groups[$i]}
		if [[ ${gok[$i]:-0} == 1 ]]; then
			n=${gmem[$i]}
		else
			# no pipeline: two forks per group cost seconds on Windows
			nt_win_cols <"$d/g.$i" >"$d/gc.$i"
			n=""
			while IFS= read -r t; do n+="${n:+,}$t"; done <"$d/gc.$i"
		fi
		printf 'G|%s|-|%s\n' "$g" "$n"
		if [[ $g == Administrators ]]; then
			local IFS=,
			for t in $n; do printf 'R|local group|0|admin|%s|0|member of Administrators\n' "$t"; done
			unset IFS
		fi
	done
	rm -rf -- "$d"
	# Keys: this user's file, and the one sshd uses for administrators.
	local dump=""
	for t in "$HOME/.ssh/authorized_keys" "${PROGRAMDATA:-C:/ProgramData}/ssh/administrators_authorized_keys"; do
		[[ -r $t ]] || continue
		n=$me
		[[ $t == *administrators_authorized_keys ]] && n=Administrators
		dump+="@@$n@@$t"$'\n'$(<"$t")$'\n'
	done
	us_keys_emit "$dump"
	return 0
}

# --- Applying the scan (fork-free) ------------------------------------------
scan_apply() { # stdin: scan_job output
	local tag a b c d e f g h i j k l m got=0 x
	U_NAME=() U_UID=() U_GID=() U_GECOS=() U_HOME=() U_SHELL=() U_HOMEOK=()
	U_PW=() U_LASTCHG=() U_MIN=() U_MAX=() U_EXP=() U_WIN=()
	G_NAME=() G_GID=() G_MEM=()
	K_USER=() K_FILE=() K_LINE=() K_OFF=() K_OPTS=() K_TYPE=() K_BITS=() K_FP=()
	K_CMT=() K_B64=() K_RAW=()
	R_FILE=() R_LINE=() R_KIND=() R_WHO=() R_NOPW=() R_TEXT=()
	H_KEY=() H_VAL=()
	local -a la_u=() la_f=() la_m=() la_w=() lw_u=() lw_t=() lw_f=() lw_w=()
	local -a lx_f=() lx_n=() lx_u=() lx_w=()
	SESS_FP="" SESS_USER="" AUTHSRC="" NOTES=()
	while IFS='|' read -r tag a b c d e f g h i j k l m x; do
		case $tag in
		O)
			UOS=$a TOOLSET=$b ME=$c OP=$d HAS_SUDO=$f HAS_VISUDO=$g SHADOW_OK=$h SUDOERS_OK=$i
			UID_MIN=${k:-1000} TODAY=${l:-0} ADMIN_GRP=$m
			IS_ROOT=0
			[[ $e == 0 ]] && IS_ROOT=1
			ADMIN=0
			[[ $UOS == windows && $x == 1 ]] && ADMIN=1
			got=1
			;;
		U)
			U_NAME+=("$a") U_UID+=("$b") U_GID+=("$c") U_GECOS+=("$d") U_HOME+=("$e")
			U_SHELL+=("$f") U_HOMEOK+=("$g") U_PW+=("$h") U_LASTCHG+=("$i") U_MIN+=("$j")
			U_MAX+=("$k") U_EXP+=("$l") U_WIN+=("$m")
			;;
		G) G_NAME+=("$a") G_GID+=("$b") G_MEM+=("${c//,/ }") ;;
		K)
			K_USER+=("$a") K_FILE+=("$b") K_LINE+=("$c") K_OFF+=("$d") K_OPTS+=("$e")
			K_TYPE+=("$f") K_BITS+=("$g") K_FP+=("$h") K_CMT+=("$i") K_B64+=("$j") K_RAW+=("$k")
			;;
		R) R_FILE+=("$a") R_LINE+=("$b") R_KIND+=("$c") R_WHO+=("$d") R_NOPW+=("$e") R_TEXT+=("$f") ;;
		H) H_KEY+=("$a") H_VAL+=("$b") ;;
		A) la_u+=("$a") la_f+=("$b") la_m+=("$d") la_w+=("$f") ;;
		W) lw_u+=("$a") lw_t+=("$b") lw_f+=("$c") lw_w+=("$d") ;;
		X) lx_f+=("$a") lx_n+=("$b") lx_u+=("$c") lx_w+=("$d") ;;
		S) SESS_FP=$a SESS_USER=$b ;;
		N)
			case $a in src:*) AUTHSRC=${a#src:} ;; *) NOTES+=("$a") ;; esac
			;;
		E) ST=error ST_ERR=$a ;;
		esac
	done
	((got)) || return 1
	ST=ok
	# Logins: failures by count, then sessions (wtmp; else the auth log), newest first.
	L_KIND=() L_USER=() L_FROM=() L_WHEN=() L_N=() L_EXTRA=()
	for ((i = 0; i < ${#lx_f[@]}; i++)); do
		L_KIND+=(fail) L_USER+=("${lx_u[$i]}") L_FROM+=("${lx_f[$i]}") L_WHEN+=("${lx_w[$i]}")
		L_N+=("${lx_n[$i]}") L_EXTRA+=("")
	done
	if ((${#lw_u[@]})); then
		for ((i = 0; i < ${#lw_u[@]}; i++)); do
			L_KIND+=(ok) L_USER+=("${lw_u[$i]}") L_FROM+=("${lw_f[$i]}") L_WHEN+=("${lw_w[$i]}")
			L_N+=(1) L_EXTRA+=("${lw_t[$i]}")
		done
	else
		for ((i = ${#la_u[@]} - 1; i >= 0; i--)); do
			L_KIND+=(ok) L_USER+=("${la_u[$i]}") L_FROM+=("${la_f[$i]}") L_WHEN+=("${la_w[$i]}")
			L_N+=(1) L_EXTRA+=("${la_m[$i]}")
		done
	fi
	derive
	return 0
}

us_uidx() { # name -> UI (index in U_*); 1 when unknown
	local i
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		[[ ${U_NAME[$i]} == "$1" ]] && UI=$i && return 0
	done
	UI=-1
	return 1
}

us_gidx() { # name -> GX; 1 when unknown
	local i
	for ((i = 0; i < ${#G_NAME[@]}; i++)); do
		[[ ${G_NAME[$i]} == "$1" ]] && GX=$i && return 0
	done
	GX=-1
	return 1
}

us_in() { # word "list" : 0 when word is one of the space-separated items
	[[ " $2 " == *" $1 "* ]]
}

us_wfield() { # key "k=v;k=v" -> WF
	local s=";$2;"
	WF=""
	[[ $s == *";$1="* ]] || return 1
	WF=${s#*;"$1"=}
	WF=${WF%%;*}
}

us_who_of() { # rule text -> WHO : its user list without blanks ("ALL, !bob" = "ALL,!bob")
	local rest=$1 t
	WHO=""
	while [[ -n $rest ]]; do
		t=${rest%%[[:space:]]*}
		rest=${rest#"$t"}
		rest=${rest#"${rest%%[![:space:]]*}"}
		WHO+=$t
		[[ $WHO == *[,!] || $rest == ,* ]] || break
	done
	WREST=$rest # the host list onwards
}

UA_N=() UA_M=() # User_Alias names and members
us_who_in() {   # "a,%g,!b" user "groups" [depth] -> 0 when the list means this user (last match wins, like sudo)
	local it neg hit j ok=1
	((${4:-0} > 5)) && return 1
	for it in ${1//,/ }; do
		neg=0 hit=0
		while [[ $it == !* ]]; do
			it=${it#!}
			neg=$((1 - neg))
		done
		case $it in
		ALL) hit=1 ;;
		%*) us_in "${it#%}" "$3" && hit=1 ;;
		"$2") hit=1 ;;
		*)
			for ((j = 0; j < ${#UA_N[@]}; j++)); do
				[[ ${UA_N[$j]} == "$it" ]] && us_who_in "${UA_M[$j]}" "$2" "$3" $((${4:-0} + 1)) && hit=1
			done
			;;
		esac
		((hit)) && ok=$neg
	done
	return "$ok"
}

us_nocomment() { # sudoers text -> NC without a trailing comment ("#1000" is a uid, "\#" a character)
	NC=$1
	[[ $NC =~ ^(.*[^\\])?[[:space:]]#([^0-9].*)?$ ]] || return 0
	while [[ $NC =~ ^(.*[^\\])[[:space:]]+#([^0-9].*)?$ ]]; do NC=${BASH_REMATCH[1]}; done
}

# The last-admin guard rests on this, so only a list that is clearly made of
# single commands is "limited". Anything else counts as full: ALL, a shell or
# su, a folder or pattern, an alias or a syntax it does not know.
us_cmds_full() { # command list [depth] -> 0 when it may give every command
	local c=$1 t b r a
	local re_tag='^[A-Z_]+[[:space:]]*:[[:space:]]*(.*)$' re_opt='^[A-Z_]+=[^[:space:]]+[[:space:]]+(.*)$'
	((${2:-0} > 5)) && return 0
	while [[ $c == *\(*\)* ]]; do
		t=${c%%\(*}
		c="$t${c#*\)}"
	done
	c=${c//\\?/_} # escaped characters are plain text
	while [[ -n $c ]]; do
		t=${c%%,*}
		if [[ $c == *,* ]]; then c=${c#*,}; else c=""; fi
		us_trim_to t "$t"
		while [[ $t =~ $re_tag || $t =~ $re_opt ]]; do t=${BASH_REMATCH[1]}; done
		case $t in
		"" | '!'* | sudoedit | "sudoedit "* | list) continue ;;
		/*)
			b=${t%%[[:space:]]*}
			[[ $t == *[:=]* || $b == */ || $b == *[*?[]* ]] && return 0
			[[ $t == "$b" ]] || continue # with arguments: that one use only
			case ${b##*/} in sh | bash | dash | ash | ksh* | mksh | zsh | fish | csh | tcsh | busybox | su | sudo | visudo) return 0 ;; esac
			continue
			;;
		esac
		[[ $t =~ ^[A-Z][A-Z0-9_]*$ && $t != ALL ]] || return 0
		a=""
		for ((r = 0; r < ${#R_KIND[@]}; r++)); do
			[[ ${R_KIND[$r]} == alias && ${R_TEXT[$r]} == Cmnd_Alias* ]] || continue
			us_nocomment "${R_TEXT[$r]#Cmnd_Alias}"
			us_trim_to b "${NC%%=*}"
			[[ $b == "$t" ]] && a=${NC#*=}
		done
		[[ -n $a ]] || return 0
		us_cmds_full "$a" $((${2:-0} + 1)) && return 0
	done
	return 1
}

us_rule_full() { # rule-index -> 0 when it allows every command, not only some
	us_nocomment "${R_TEXT[$1]}"
	us_cmds_full "${NC#*=}"
}

# sudoers(5) Host_List: a name without a dot is compared with the short host
# name, one with a dot with the full name (case-insensitive, wildcards as in
# sudo). IPs, networks and +netgroups need the interfaces or NIS: any of
# them makes the whole list "cannot tell", which the guards treat as
# "may apply" — never as "is not an admin here".
HA_N=() HA_M=() # Host_Alias names and members
US_HOST=""      # this host's name ($HOSTNAME, set in derive)
us_host_in() {  # "h1,!h2,ALIAS" [depth] -> 0 this host, 1 not, 2 cannot tell (last match wins)
	local it neg hit ok=1 unk=0 j r nm nc=0
	local -a items
	((${2:-0} > 5)) && return 2
	[[ -n $US_HOST ]] || return 2
	IFS=, read -r -a items <<<"$1"
	for it in ${items[@]+"${items[@]}"}; do
		neg=0 hit=0
		while [[ $it == !* ]]; do
			it=${it#!}
			neg=$((1 - neg))
		done
		if [[ -z $it ]]; then
			continue
		elif [[ $it == ALL ]]; then
			hit=1
		elif [[ $it == +* || $it == *[:/]* || $it =~ ^[0-9.]+$ ]]; then
			unk=1
		elif [[ $it =~ ^[A-Z][A-Z0-9_]*$ ]]; then
			r=2 # an alias that is not defined is a sudoers error: cannot tell
			for ((j = 0; j < ${#HA_N[@]}; j++)); do
				if [[ ${HA_N[$j]} == "$it" ]]; then
					us_host_in "${HA_M[$j]}" $((${2:-0} + 1))
					r=$?
					break
				fi
			done
			((r == 2)) && unk=1
			((r == 0)) && hit=1
		else
			nm=$US_HOST
			[[ $it == *.* ]] || nm=${US_HOST%%.*}
			# Case-insensitive like sudo; nocasematch also bends =~, so only here.
			shopt -q nocasematch || {
				shopt -s nocasematch
				nc=1
			}
			# shellcheck disable=SC2053 # $it is a pattern, as in sudo
			[[ $nm == $it ]] && hit=1
			((nc)) && shopt -u nocasematch
			nc=0
		fi
		((hit)) && ok=$neg
	done
	((unk)) && return 2
	return "$ok"
}

us_rule_host() { # rule-index -> 0 this host, 1 other hosts only, 2 cannot tell
	us_nocomment "${R_TEXT[$1]}"
	us_who_of "$NC"
	local h=${WREST%%=*}
	h=${h//[[:space:]]/}
	[[ -n $h ]] || return 2
	us_host_in "$h"
}

derive() { # per-user state, groups, sudo, keys; per-group primaries and sudo
	local i j u g w p st code n nk weak off m r who gm v lim
	# Group members (secondary) and primary groups.
	G_PRIM=() G_SUDO=()
	for ((j = 0; j < ${#G_NAME[@]}; j++)); do G_PRIM+=("") G_SUDO+=(""); done
	U_GROUPS=() U_STATE=() U_CODE=() U_HUMAN=() U_SUDO=() U_LIM=() U_NOPW=() U_KEYS=() U_WEAK=()
	U_OFF=() U_LAST=() U_PWTXT=() U_EXPTXT=() U_SSH=() U_ADMIN=()
	# User_Alias members, for sudoers rules written against an alias.
	UA_N=() UA_M=()
	local bang='![[:space:]]'
	for ((r = 0; r < ${#R_KIND[@]}; r++)); do
		[[ ${R_KIND[$r]} == alias && ${R_TEXT[$r]} == User_Alias* ]] || continue
		us_nocomment "${R_TEXT[$r]#User_Alias}"
		w=$NC
		us_trim_to v "${w%%=*}"
		UA_N+=("$v")
		w=${w#*=}
		while [[ $w == *$bang* ]]; do w=${w//$bang/!}; done # "! bob" = "!bob"
		UA_M+=("$w")
	done
	# Host_Alias members (several definitions may share a line, split by ":"),
	# then whether each rule is for this host (R_HOST: 0 yes, 1 no, 2 cannot tell).
	US_HOST=${HOSTNAME:-} HA_N=() HA_M=() R_HOST=()
	local -a hdefs
	for ((r = 0; r < ${#R_KIND[@]}; r++)); do
		[[ ${R_KIND[$r]} == alias && ${R_TEXT[$r]} == Host_Alias* ]] || continue
		us_nocomment "${R_TEXT[$r]#Host_Alias}"
		IFS=: read -r -a hdefs <<<"$NC"
		for w in ${hdefs[@]+"${hdefs[@]}"}; do
			[[ $w == *=* ]] || continue
			us_trim_to v "${w%%=*}"
			w=${w#*=}
			HA_N+=("$v") HA_M+=("${w//[[:space:]]/}")
		done
	done
	for ((r = 0; r < ${#R_KIND[@]}; r++)); do
		if [[ ${R_KIND[$r]} == rule ]]; then
			us_rule_host "$r"
			R_HOST+=("$?")
		else
			R_HOST+=(0)
		fi
	done
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		u=${U_NAME[$i]}
		# Groups: the primary (by gid) and every group listing the user.
		w=""
		for ((j = 0; j < ${#G_NAME[@]}; j++)); do
			if [[ ${G_GID[$j]} == "${U_GID[$i]}" && ${U_GID[$i]} != - ]]; then
				w="${G_NAME[$j]} $w"
				G_PRIM[j]="${G_PRIM[$j]:+${G_PRIM[$j]} }$u"
			elif us_in "$u" "${G_MEM[$j]}"; then
				w+="${G_NAME[$j]} "
			fi
		done
		w=${w% }
		U_GROUPS+=("$w")
		# Human accounts: root, uid >= UID_MIN (not nobody), every Windows account.
		m=0
		if [[ $UOS == windows ]]; then
			m=1
		elif [[ ${U_UID[$i]} =~ ^[0-9]+$ ]]; then
			((U_UID[i] == 0 || (U_UID[i] >= UID_MIN && U_UID[i] != 65534))) && m=1
			[[ $UOS == macos && $u == _* ]] && m=0
		fi
		U_HUMAN+=("$m")
		# Sudo / admin.
		p="" n=0 lim=0
		if [[ ${U_UID[$i]} == 0 ]]; then
			p="root (uid 0)"
		elif [[ $UOS == windows ]]; then
			us_in Administrators "$w" && p="Administrators group"
		elif [[ $UOS == macos ]]; then
			us_in admin "$w" && p="admin group"
		fi
		if [[ -z $p ]] && ((SUDOERS_OK)) && [[ $UOS != windows ]]; then
			for ((r = 0; r < ${#R_KIND[@]}; r++)); do
				[[ ${R_KIND[$r]} == rule ]] || continue
				((R_HOST[r] == 1)) && continue # written for other hosts
				us_who_in "${R_WHO[$r]}" "$u" "$w" || continue
				((R_NOPW[r])) && n=1
				# A rule for every command outranks one for some of them, and
				# a rule surely for this host one whose host cannot be told.
				if us_rule_full "$r"; then
					if ((R_HOST[r] == 2)); then
						[[ -z $p || $lim == 1 ]] && p="${R_WHO[$r]} · ${R_FILE[$r]##*/}:${R_LINE[$r]}" && lim=3
					else
						[[ -z $p || $lim != 0 ]] && p="${R_WHO[$r]} · ${R_FILE[$r]##*/}:${R_LINE[$r]}" && lim=0
					fi
				elif [[ -z $p ]]; then
					p="${R_WHO[$r]} · ${R_FILE[$r]##*/}:${R_LINE[$r]}" lim=1
				fi
			done
			((lim == 1)) && p="limited: $p"
			((lim == 3)) && p="host unknown: $p"
		elif [[ -z $p ]] && [[ $UOS == linux ]]; then
			for g in sudo wheel admin; do
				us_in "$g" "$w" && p="group $g (assumed)" lim=2 && break
			done
		fi
		U_SUDO+=("$p") U_LIM+=("$lim")
		U_NOPW+=("$n")
		# Keys.
		nk=0 weak=0 off=0
		for ((j = 0; j < ${#K_USER[@]}; j++)); do
			[[ ${K_USER[$j]} == "$u" ]] || continue
			nk=$((nk + 1))
			((K_OFF[j])) && off=$((off + 1))
			sk_kweak "${K_TYPE[$j]}" "${K_BITS[$j]}"
			(($? < 2)) && weak=$((weak + 1))
		done
		U_KEYS+=("$nk") U_WEAK+=("$weak") U_OFF+=("$off")
		# Last login.
		w=""
		for ((j = 0; j < ${#L_KIND[@]}; j++)); do
			[[ ${L_KIND[$j]} == ok && ${L_USER[$j]} == "$u" ]] || continue
			w="${L_WHEN[$j]}${L_FROM[$j]:+ from ${L_FROM[$j]}}"
			break
		done
		U_LAST+=("$w")
		us_user_state "$i" "$((nk - off))"
		U_STATE+=("$UST") U_CODE+=("$UCODE") U_PWTXT+=("$UPW") U_EXPTXT+=("$UEX")
		us_ssh_access "$i"
		U_SSH+=("$SSHA")
	done
	# Group sudo rules.
	for ((r = 0; r < ${#R_KIND[@]}; r++)); do
		[[ ${R_KIND[$r]} == rule || ${R_KIND[$r]} == admin ]] || continue
		for who in ${R_WHO[$r]//,/ }; do
			[[ $who == %* ]] || continue
			us_gidx "${who#%}" && G_SUDO[GX]="${R_FILE[$r]##*/}:${R_LINE[$r]}"
		done
	done
	[[ $UOS == windows ]] && us_gidx Administrators && G_SUDO[GX]="local admins"
	[[ $UOS == macos ]] && us_gidx admin && G_SUDO[GX]="admin group"
	if [[ $UOS == linux ]] && ((! SUDOERS_OK)); then
		for g in sudo wheel admin; do us_gidx "$g" && [[ -z ${G_SUDO[$GX]} ]] && G_SUDO[GX]="usually sudo"; done
	fi
	# Who still counts as an admin able to log in (for the last-admin guard).
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		m=0
		if [[ -n ${U_SUDO[$i]} ]] && ((U_LIM[i] != 1 && U_LIM[i] != 3)); then
			case ${U_STATE[$i]} in locked | expired | disabled | "empty pw" | "no login") ;; *) m=1 ;; esac
			# No password and no key: cannot log in — except the operator, who is in now.
			[[ ${U_STATE[$i]} == "no passwd" && ${U_NAME[$i]} != "$OP" ]] && m=0
			# root counts only when it can log in with a password or a key.
			if [[ ${U_UID[$i]} == 0 ]]; then
				[[ ${U_STATE[$i]} == active || ${U_STATE[$i]} == "keys only" ]] || m=0
			fi
		fi
		U_ADMIN+=("$m")
	done
}

us_trim_to() { # var text : text without surrounding blanks
	local _t=$2
	_t=${_t#"${_t%%[![:space:]]*}"}
	printf -v "$1" '%s' "${_t%"${_t##*[![:space:]]}"}"
}

us_user_state() { # index active-keys -> UST / UCODE / UPW / UEX
	local i=$1 nk=$2 p=${U_PW[$1]} lc=${U_LASTCHG[$1]} mx=${U_MAX[$1]} ex=${U_EXP[$1]} sh=${U_SHELL[$1]}
	local nolog=0 acc=""
	UST=active UCODE=g UPW="" UEX="never"
	case $sh in */nologin | */false | "") nolog=1 ;; esac
	if [[ $UOS == windows ]]; then
		us_wfield active "${U_WIN[$i]}"
		[[ $WF == No ]] && UST=disabled UCODE=y
		us_wfield pwset "${U_WIN[$i]}"
		UPW="set ${WF:-?}"
		us_wfield pwexp "${U_WIN[$i]}"
		[[ -n $WF ]] && UPW+=" · expires ${WF}"
		us_wfield exp "${U_WIN[$i]}"
		UEX=${WF:-?}
		return
	fi
	if [[ $p == mac || $p == mac-off ]]; then
		UPW="managed by macOS"
		if [[ $p == mac-off ]]; then
			UPW+=" · account disabled"
			UST=disabled UCODE=y
		elif ((nolog)); then
			UST="no login" UCODE=d
		fi
		((U_HUMAN[i])) || UCODE=d
		return
	fi
	if [[ -n $ex && $ex =~ ^[0-9]+$ ]]; then
		dt_to_iso "$ex"
		UEX=$DT
		((ex <= TODAY)) && acc=expired
	fi
	case $p in
	"?") UPW="unknown (S reads it as root)" ;;
	"") UPW="EMPTY — no password needed" ;;
	"!" | "!!" | "*" | "*LK*") UPW="none set" ;;
	"!*") UPW="none set, locked" ;;
	"!"*) UPW="set, locked" ;;
	*) UPW="set" ;;
	esac
	if [[ $p != "?" && -n $lc && $lc =~ ^[0-9]+$ ]]; then
		if ((lc == 0)); then
			UPW+=" · must change at next login"
		else
			UPW+=" · changed $((TODAY - lc)) d ago"
			if [[ $mx =~ ^[0-9]+$ ]] && ((mx < 99999)); then
				if ((lc + mx < TODAY)); then UPW+=" · EXPIRED"; else UPW+=" · max ${mx} d"; fi
			fi
		fi
	fi
	if [[ -n $acc ]]; then
		UST=expired UCODE=y
	elif [[ $p == "!"* && $p != "!" && $p != "!!" ]]; then
		UST=locked UCODE=y
	elif [[ -z $p ]]; then
		UST="empty pw" UCODE=r
	elif ((nolog)); then
		UST="no login" UCODE=d
	elif [[ $p != "?" && $lc == 0 ]]; then
		UST="must chg" UCODE=y
	elif [[ $p != "?" && $mx =~ ^[0-9]+$ && $lc =~ ^[0-9]+$ ]] && ((mx < 99999 && lc + mx < TODAY)); then
		UST="pw expired" UCODE=y
	elif [[ $p == "!" || $p == "!!" || $p == "*" ]]; then
		if ((nk > 0)); then UST="keys only" UCODE=g; else UST="no passwd" UCODE=d; fi
	fi
	((U_HUMAN[i])) || { [[ $UCODE == g ]] && UCODE=d; }
}

us_ssh_access() { # index -> SSHA, what sshd's policy says about this account
	local i=$1 u=${U_NAME[$1]} k v j t
	SSHA=""
	[[ $UOS == windows ]] && return
	for ((j = 0; j < ${#H_KEY[@]}; j++)); do
		k=${H_KEY[$j]} v=${H_VAL[$j]}
		case $k in
		[Pp]ermit[Rr]oot[Ll]ogin) [[ ${U_UID[$i]} == 0 ]] && SSHA="root login: $v" ;;
		[Dd]eny[Uu]sers) for t in $v; do [[ ${t%@*} == "$u" ]] && SSHA="denied (DenyUsers)" && return; done ;;
		[Aa]llow[Uu]sers)
			SSHA="denied (not in AllowUsers)"
			for t in $v; do [[ ${t%@*} == "$u" ]] && SSHA="allowed (AllowUsers)"; done
			[[ $SSHA == denied* ]] && return
			;;
		[Aa]llow[Gg]roups)
			SSHA="denied (not in AllowGroups)"
			for t in $v; do us_in "$t" "${U_GROUPS[$i]}" && SSHA="allowed (AllowGroups)"; done
			[[ $SSHA == denied* ]] && return
			;;
		[Dd]eny[Gg]roups) for t in $v; do us_in "$t" "${U_GROUPS[$i]}" && SSHA="denied (DenyGroups)" && return; done ;;
		esac
	done
}

# --- Job control --------------------------------------------------------------
start_scan() { # [toast when finished]
	SCAN_DONE_MSG=${1:-}
	BUSY_MSG="reading accounts…"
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
			[[ $ST == ok ]] || ST=error ST_ERR="could not read the accounts" # keep good data
			build_list
			toast "could not read the accounts — press r to retry" "$RE"
		fi
		;;
	act)
		if ((rc == 0)); then act_apply; else toast "✖ action failed" "$RE"; fi
		start_scan
		;;
	esac
	return 0
}

# --- Lists --------------------------------------------------------------------
key_state() { # key index -> KYS (word) / KYC (code)
	local j=$1
	sk_kshort "${K_TYPE[$j]}" "${K_BITS[$j]}"
	KYS=$KS KYC=g
	sk_kweak "${K_TYPE[$j]}" "${K_BITS[$j]}"
	case $? in 0) KYC=r ;; 1) KYC=y ;; esac
	((K_OFF[j])) && KYC=d
}

sheet_columns() { # the list's headings and extra columns (lib/tui.sh "List columns")
	case $SHEET in
	0) COLH=(USER STATE RIGHTS UID:6:r KEYS:4:r "LAST LOGIN:20:n" "FULL NAME:22" GROUPS:34 SHELL:18 HOME:26) ;;
	1) COLH=(GROUP MEMBERS GID "WHO:48" SUDO:20) ;;
	2) COLH=(KEY TYPE USER OPTIONS:24 "FINGERPRINT:24" FILE:40) ;;
	3) COLH=("WHO / FROM" "HOW" RESULT "WHEN:24:n" "TRIED:36") ;;
	4) COLH=(RULE KIND FILE LINE:4:r WHO:20) ;;
	esac
}

row_cols() { # item index -> ROWC
	local i=$1 a=""
	case $SHEET in
	0)
		if [[ $UOS == windows ]]; then
			us_wfield last "${U_WIN[i]}"
			a=$WF
		else
			a=${U_LAST[i]}
		fi
		ROWC=("${U_UID[i]}" "${U_KEYS[i]}" "$a" "${U_GECOS[i]%%,*}" "${U_GROUPS[i]}" "${U_SHELL[i]##*/}" "${U_HOME[i]}")
		[[ ${ROWC[1]} == 0 ]] && ROWC[1]=""
		;;
	1)
		a="${G_MEM[i]} ${G_PRIM[i]}"
		a=${a# }
		a=${a% }
		ROWC=("${a// /, }" "${G_SUDO[i]}")
		;;
	2)
		a="${K_FILE[i]}:${K_LINE[i]}"
		ROWC=("${K_OPTS[i]}" "${K_FP[i]#SHA256:}" "$a")
		;;
	3)
		[[ ${L_KIND[i]} == fail ]] && a=${L_USER[i]}
		ROWC=("${L_WHEN[i]}" "$a")
		;;
	4) ROWC=("${R_LINE[i]}" "${R_WHO[i]}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i n code aux nocase=0 h=0 nm
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do ((U_HUMAN[i] || SHOW_SYS)) && h=$((h + 1)); done
	CNT=("$h" "${#G_NAME[@]}" "${#K_USER[@]}" "${#L_KIND[@]}" "${#R_KIND[@]}")
	shopt -q nocasematch || {
		shopt -s nocasematch
		nocase=1
	}
	if [[ $ST == ok ]]; then
		case $SHEET in
		0)
			for ((i = 0; i < ${#U_NAME[@]}; i++)); do
				((U_HUMAN[i] || SHOW_SYS)) || continue
				aux=""
				if [[ -n ${U_SUDO[$i]} ]]; then
					case ${U_LIM[$i]} in 1) aux=limited ;; 2 | 3) aux="sudo?" ;; *) aux=sudo ;; esac
				fi
				[[ ${U_UID[$i]} == 0 ]] && aux=root
				[[ $UOS == windows && -n ${U_SUDO[$i]} ]] && aux=admin
				add_row "$i" "${U_NAME[$i]}" "${U_STATE[$i]}" "${U_CODE[$i]}" "$aux" \
					"${U_NAME[$i]} ${U_GECOS[$i]} ${U_STATE[$i]} ${U_GROUPS[$i]} $aux ${U_SHELL[$i]}"
			done
			;;
		1)
			for ((i = 0; i < ${#G_NAME[@]}; i++)); do
				n=0
				for nm in ${G_MEM[$i]} ${G_PRIM[$i]}; do n=$((n + 1)); done
				code=d
				((n > 0)) && code=g
				[[ -n ${G_SUDO[$i]} ]] && code=y
				aux=${G_GID[$i]}
				us_keyword "$n" user
				add_row "$i" "${G_NAME[$i]}" "$KW" "$code" "$aux" \
					"${G_NAME[$i]} ${G_MEM[$i]} ${G_PRIM[$i]} ${G_SUDO[$i]:+sudo}"
			done
			;;
		2)
			for ((i = 0; i < ${#K_USER[@]}; i++)); do
				key_state "$i"
				nm=${K_CMT[$i]}
				[[ -n $nm ]] || nm=${K_FP[$i]:-key ${K_LINE[$i]}}
				add_row "$i" "$nm" "$KYS" "$KYC" "${K_USER[$i]}" \
					"$nm ${K_USER[$i]} ${K_TYPE[$i]} ${K_FP[$i]} ${K_OPTS[$i]}"
			done
			;;
		3)
			for ((i = 0; i < ${#L_KIND[@]}; i++)); do
				if [[ ${L_KIND[$i]} == fail ]]; then
					code=y
					((L_N[i] >= 10)) && code=r
					n="${L_N[$i]} fails"
					((L_N[i] == 1)) && n="1 fail"
					add_row "$i" "${L_FROM[$i]}" "$n" "$code" "fail" \
						"${L_FROM[$i]} ${L_USER[$i]} failed"
				else
					add_row "$i" "${L_USER[$i]} · ${L_FROM[$i]:-local}" "${L_EXTRA[$i]}" g "ok" \
						"${L_USER[$i]} ${L_FROM[$i]} ${L_WHEN[$i]} ok"
				fi
			done
			;;
		4)
			for ((i = 0; i < ${#R_KIND[@]}; i++)); do
				case ${R_KIND[$i]} in
				rule)
					code=g n=password
					((R_NOPW[i])) && code=y n="no passwd"
					;;
				admin) code=g n=admin ;;
				*) code=d n=${R_KIND[$i]} ;;
				esac
				nm=${R_TEXT[$i]}
				add_row "$i" "$nm" "$n" "$code" "${R_FILE[$i]##*/}" "$nm ${R_FILE[$i]} ${R_KIND[$i]}"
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

prim_label() { # -> PRIM, what Enter does for the selection
	if [[ $ST != ok ]]; then
		PRIM=retry
		return
	fi
	if ! sel_gi; then
		PRIM=refresh
		case $SHEET in 0 | 1 | 2 | 4) PRIM=new ;; esac
		return
	fi
	case $SHEET in
	0) PRIM=edit ;;
	1) PRIM=members ;;
	*) PRIM=view ;;
	esac
}

# --- Detail pane --------------------------------------------------------------
det_missing() {
	det_head "users"
	if [[ $ST == pending ]]; then
		DL+=("${DI}reading accounts…${R}")
	else
		DL+=("${RE}${ST_ERR:-could not read the accounts}${R}")
		DL+=("")
		dl_wrap "$TX" "Press r to try again."
	fi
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
	2)
		DL+=("${DI}no authorized keys found${R}")
		DL+=("")
		dl_wrap "$TX" "Keys of other accounts need root to read: press S. K on a user (or i here) adds one."
		DL+=("")
		dl_keys "i|add a key" "S|rescan as root"
		;;
	3)
		DL+=("${DI}no logins recorded${R}")
		DL+=("")
		if [[ $UOS == windows ]]; then
			dl_wrap "$TX" "Windows keeps logins in the event log; each account's last logon is on the USERS sheet."
		else
			dl_wrap "$TX" "Read from wtmp (last) and the auth log (${AUTHSRC:-not found}). The auth log usually needs root: press S."
		fi
		;;
	4)
		DL+=("${DI}no sudo rules${R}")
		DL+=("")
		if ((SUDOERS_OK)); then
			dl_keys "i|new rule"
		else
			dl_wrap "$TX" "The sudoers files are readable by root only: press S to read them through sudo."
		fi
		;;
	*) DL+=("${DI}nothing here${R}") ;;
	esac
}

us_keyword() { # n word -> KW, "1 key" / "3 keys"
	if (($1 == 1)); then KW="1 $2"; else KW="$1 ${2}s"; fi
}

us_dot_row() { # label code text : a detail row "label   ● text", the dot in the state color
	local lbl t v
	printf -v lbl '%-9s' "$1"
	dot_of "$2"
	ctl_clean t "$3"
	fit_to v "$t" $((DET_W - 11))
	DL+=("${DI}${lbl}${R}${DC}${DG}${R} ${MU}${v}${R}")
}

us_user_keys() { # user [key index to skip] : one row per authorized key of the user
	local j n=0 lbl=keys t
	for ((j = 0; j < ${#K_USER[@]}; j++)); do
		[[ ${K_USER[$j]} == "$1" && $j != "${2:--1}" ]] || continue
		key_state "$j"
		t=$KYS
		((K_OFF[j])) && t+=" off"
		t+=" · ${K_CMT[$j]:-line ${K_LINE[$j]}}"
		us_dot_row "$lbl" "$KYC" "$t"
		lbl=""
		n=$((n + 1))
		((n >= 40)) && break
	done
	return 0
}

us_user_logins() { # user [login index to skip] [last] : the user's sessions, newest first, and failed tries
	# A session whose time starts the "last" text is already on screen.
	local j n=0 lbl=recent nf=0
	for ((j = 0; j < ${#L_KIND[@]}; j++)); do
		[[ $j != "${2:--1}" ]] || continue
		if [[ ${L_KIND[$j]} == fail ]]; then
			[[ " ${L_USER[$j]} " == *" $1 "* ]] && nf=$((nf + 1))
			continue
		fi
		[[ ${L_USER[$j]} == "$1" ]] || continue
		[[ -n ${3:-} && -n ${L_WHEN[$j]} && $3 == "${L_WHEN[$j]}"* ]] && continue
		((n < 8)) && det_field "$lbl" "${L_WHEN[$j]} · ${L_FROM[$j]:-local}"
		lbl=""
		n=$((n + 1))
	done
	((n > 8)) && det_field "" "(+$((n - 8)) more)"
	((nf)) && us_dot_row failed y "tried from $nf source(s)"
	return 0
}

us_pw_age() { # index : password age against its maximum (shadow), as a ruler
	local i=$1 lc=${U_LASTCHG[$1]} mx=${U_MAX[$1]} wn=${U_WIN[$1]} age c=""
	[[ $UOS != windows && $lc =~ ^[0-9]+$ && $mx =~ ^[0-9]+$ ]] || return 0
	((lc > 0 && mx > 0 && mx < 99999 && TODAY > 0)) || return 0
	[[ $wn =~ ^[0-9]+$ ]] || wn=7
	((wn >= mx)) && wn=0
	age=$((TODAY - lc))
	((age < 0)) && age=0
	((age >= mx - wn)) && c=y
	((age > mx)) && c=r
	det_ruler_row "pw age" "$age" $((mx - wn)) "$mx" $((mx + mx / 4)) "$age of $mx d" "$c"
}

det_user() {
	local i=$1 v
	det_head "${U_NAME[$i]}"
	det_state "${U_CODE[$i]}" "${U_STATE[$i]}"
	if [[ $UOS != windows ]]; then
		det_field ids "uid ${U_UID[$i]} · gid ${U_GID[$i]}"
	fi
	[[ -n ${U_GECOS[$i]} ]] && det_field name "${U_GECOS[$i]%%,*}"
	v=${U_HOME[$i]}
	((U_HOMEOK[i])) || v+=" (missing)"
	det_field home "$v"
	[[ $UOS != windows ]] && det_field shell "${U_SHELL[$i]:--}"
	det_sub "access"
	det_list groups "${U_GROUPS[$i]}" " "
	v=${U_SUDO[$i]:-no}
	((U_NOPW[i])) && v+=" · NOPASSWD"
	det_field sudo "$v"
	[[ -n ${U_SSH[$i]} ]] && det_field ssh "${U_SSH[$i]}"
	det_sub "password"
	det_long status "${U_PWTXT[$i]:--}" 2
	us_pw_age "$i"
	det_field expires "${U_EXPTXT[$i]}"
	det_sub "logins"
	if [[ $UOS == windows ]]; then
		us_wfield last "${U_WIN[$i]}"
		det_field last "${WF:--}"
	else
		det_field last "${U_LAST[$i]:--}"
	fi
	us_user_logins "${U_NAME[$i]}" -1 "${U_LAST[$i]:-}"
	us_keyword "${U_KEYS[$i]}" key
	v=$KW
	((U_WEAK[i])) && v+=" · ${U_WEAK[$i]} weak"
	((U_OFF[i])) && v+=" · ${U_OFF[$i]} off"
	det_sub "ssh keys"
	det_field count "$v"
	us_user_keys "${U_NAME[$i]}"
	# Notes worth acting on.
	[[ ${U_NAME[$i]} == "$OP" ]] && DL+=("${A}this is you — delete, lock and revoke are refused${R}")
	if ((U_ADMIN[i])); then
		us_admins_but "${U_NAME[$i]}"
		((NADM == 0)) && DL+=("${YE}the only admin that can log in${R}")
	fi
	[[ ${U_STATE[$i]} == locked ]] && ((U_KEYS[i] - U_OFF[i] > 0)) &&
		DL+=("${YE}locked, but its SSH keys still log in${R}")
	[[ ${U_STATE[$i]} == "empty pw" ]] && DL+=("${RE}empty password: anyone may log in${R}")
	cta_mark
	dl_cta "${U_CODE[$i]}" "${U_STATE[$i]}" "edit"
	local on=unlock off=lock
	us_win && on=enable off=disable
	if [[ ${U_STATE[$i]} == locked || ${U_STATE[$i]} == expired || ${U_STATE[$i]} == disabled ]]; then
		dl_keys "t|$on" "A|sudo" "K|add key" "P|password" "d|delete" "v|view"
	else
		dl_keys "t|$off" "A|sudo" "K|add key" "P|password" "d|delete" "v|view"
	fi
}

det_group() {
	local i=$1 v
	det_head "${G_NAME[$i]}"
	det_field gid "${G_GID[$i]}"
	det_list members "${G_MEM[$i]}" " "
	det_list primary "${G_PRIM[$i]}" " "
	[[ -n ${G_SUDO[$i]} ]] && det_field sudo "${G_SUDO[$i]}"
	# The accounts in it (members and primary) by the state the USERS list shows.
	local u ng=0 ny=0 nr=0 nd=0
	for u in ${G_MEM[$i]} ${G_PRIM[$i]}; do
		us_uidx "$u" || continue
		case ${U_CODE[$UI]} in g) ng=$((ng + 1)) ;; y) ny=$((ny + 1)) ;; r) nr=$((nr + 1)) ;; *) nd=$((nd + 1)) ;; esac
	done
	if ((ng + ny + nr + nd > 1)); then
		det_sub "accounts"
		det_stack states "can log in|$ng|g|$ng" "locked / expired|$ny|y|$ny" "empty pw|$nr|r|$nr" "no login|$nd|d|$nd"
	fi
	[[ ${G_GID[$i]} =~ ^[0-9]+$ ]] && ((G_GID[i] < UID_MIN)) && DL+=("${DI}system group${R}")
	cta_mark
	dl_cta d "${G_NAME[$i]}" "edit members"
	dl_keys "e|members" "n|rename" "d|delete" "i|new group"
}

det_key() {
	local i=$1 v
	key_state "$i"
	det_head "${K_CMT[$i]:-key ${K_LINE[$i]}}"
	v=$KYS
	((K_OFF[i])) && v="off (#~) · $v"
	det_state "$KYC" "$v"
	det_field user "${K_USER[$i]}"
	det_field sha256 "${K_FP[$i]#SHA256:}"
	[[ -n ${K_OPTS[$i]} ]] && det_field options "${K_OPTS[$i]}"
	det_field file "${K_FILE[$i]}:${K_LINE[$i]}"
	sk_kweak "${K_TYPE[$i]}" "${K_BITS[$i]}"
	case $? in
	0) DL+=("${RE}weak: DSA or RSA under 2048 bits — replace it${R}") ;;
	1) DL+=("${YE}RSA under 3072 bits — consider ed25519${R}") ;;
	esac
	[[ -n $SESS_FP && ${K_FP[$i]} == "$SESS_FP" ]] && DL+=("${A}your current SSH session logged in with it${R}")
	local j m=0
	for ((j = 0; j < ${#K_USER[@]}; j++)); do [[ ${K_USER[$j]} == "${K_USER[$i]}" && $j != "$i" ]] && m=$((m + 1)); done
	if ((m)); then
		det_sub "other keys of ${K_USER[$i]}"
		us_user_keys "${K_USER[$i]}" "$i"
		key_state "$i" # the rows above left another key's state
	fi
	cta_mark
	dl_cta "$KYC" "$KYS" "view"
	if ((K_OFF[i])); then
		dl_keys "t|enable" "e|options" "d|remove" "i|add key"
	else
		dl_keys "t|disable" "e|options" "d|remove" "i|add key"
	fi
}

det_login() {
	local i=$1
	if [[ ${L_KIND[$i]} == fail ]]; then
		local c=y
		((L_N[i] >= 10)) && c=r
		det_head "${L_FROM[$i]}"
		det_state "$c" "${L_N[$i]} failed attempts"
		det_list tried "${L_USER[$i]}" " "
		det_field last "${L_WHEN[$i]}"
		det_field source "${AUTHSRC:--}"
		# Failures are listed by count: the first rows are the worst sources.
		local j n=0 code
		local -a bars=()
		for ((j = 0; j < ${#L_KIND[@]} && n < 6; j++)); do
			[[ ${L_KIND[$j]} == fail ]] || continue
			((n == 5 && j < i)) && j=$i # the selection takes the last bar
			code=y
			((j == i)) && code=a
			bars+=("${L_FROM[$j]//|//}|${L_N[$j]}|${L_N[$j]}|$code")
			n=$((n + 1))
		done
		if ((n > 1)); then
			det_sub "failed attempts by source"
			det_bars 0 "${bars[@]}"
		fi
		DL+=("")
		dl_wrap "$DI" "i bans it with fail2ban or CrowdSec for a while (security tool); to block it for good: the firewall tool, i, deny from ${L_FROM[$i]}."
		cta_mark
		dl_cta y "failed" "view log lines"
		dl_keys "v|log lines" "i|ban the address" "L|whole log"
	else
		det_head "${L_USER[$i]}"
		det_state g "logged in"
		det_field from "${L_FROM[$i]:-local}"
		det_field when "${L_WHEN[$i]}"
		det_field via "${L_EXTRA[$i]:--}"
		local j m=0
		for ((j = 0; j < ${#L_KIND[@]}; j++)); do [[ ${L_KIND[$j]} == ok && ${L_USER[$j]} == "${L_USER[$i]}" && $j != "$i" ]] && m=$((m + 1)); done
		((m)) && det_sub "other logins of ${L_USER[$i]}"
		us_user_logins "${L_USER[$i]}" "$i"
		cta_mark
		dl_cta g "ok" "view log lines"
		dl_keys "v|log lines" "L|whole log"
	fi
}

det_rule() {
	local i=$1 code=d
	det_head "${R_WHO[$i]:-${R_KIND[$i]}}"
	case ${R_KIND[$i]} in rule | admin) code=g ;; esac
	((R_NOPW[i])) && code=y
	local v=${R_KIND[$i]}
	((R_NOPW[i])) && v+=" · NOPASSWD"
	det_state "$code" "$v"
	det_field file "${R_FILE[$i]}:${R_LINE[$i]}"
	dl_wrap "$TX" "${R_TEXT[$i]}"
	[[ ${R_FILE[$i]} == /etc/sudoers.d/cli-toolbox-* ]] && DL+=("${DI}written by this tool${R}")
	cta_mark
	dl_cta "$code" "${R_KIND[$i]}" "view the file"
	if [[ ${R_FILE[$i]} == /etc/sudoers.d/* ]]; then
		dl_keys "e|edit (visudo)" "d|remove file" "T|check" "i|new rule"
	else
		dl_keys "e|edit (visudo)" "T|check" "i|new rule"
	fi
}

build_details() { # [visible rows]
	DL=()
	CTA_AT=-1
	if [[ $ST != ok ]]; then
		det_missing
		return
	fi
	if ! sel_gi; then
		det_empty
		return
	fi
	case $SHEET in
	0) det_user "$GI" ;;
	1) det_group "$GI" ;;
	2) det_key "$GI" ;;
	3) det_login "$GI" ;;
	4) det_rule "$GI" ;;
	esac
	det_trim "${1:-0}"
}

us_admins_but() { # name -> NADM, admins able to log in other than this one
	local i
	NADM=0
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		[[ ${U_NAME[$i]} == "$1" ]] && continue
		((U_ADMIN[i])) && NADM=$((NADM + 1))
	done
}

# --- Sheet-layer hooks (lib/tui.sh "Sheet layer") -----------------------------
sheet_keys() {
	case $SHEET in
	0) KK=("i|new" "t|lock" "A|sudo" "K|key" "d|delete" "P|passwd" "S|as root" "p|system" "v|view" "E|expiry" "W|must chg" "n|rename") ;;
	1) KK=("i|new" "e|members" "d|delete" "n|rename" "v|view") ;;
	2) KK=("i|add" "t|on/off" "d|remove" "e|options" "v|view" "S|as root") ;;
	3) KK=("v|lines" "i|ban" "L|whole log" "S|as root") ;;
	4) KK=("i|new" "e|edit" "d|remove" "T|check" "v|view" "S|as root") ;;
	esac
}

sheet_legend() {
	case $SHEET in
	0)
		ST_C="  ${GR}●${R}${DI} can log in  ${R}${YE}●${R}${DI} locked / expired  ${R}${RE}●${R}${DI} empty password  ${R}${DI}○ no login${R}"
		ST_P="  ● can log in  ● locked / expired  ● empty password  ○ no login"
		;;
	1)
		ST_C="  ${GR}●${R}${DI} has members  ${R}${YE}●${R}${DI} grants sudo  ${R}${DI}○ empty${R}"
		ST_P="  ● has members  ● grants sudo  ○ empty"
		;;
	2)
		ST_C="  ${GR}●${R}${DI} ok  ${R}${YE}●${R}${DI} rsa < 3072  ${R}${RE}●${R}${DI} weak  ${R}${DI}○ off${R}"
		ST_P="  ● ok  ● rsa < 3072  ● weak  ○ off"
		;;
	3)
		ST_C="  ${GR}●${R}${DI} login  ${R}${YE}●${R}${DI} failed  ${R}${RE}●${R}${DI} 10+ failures${R}"
		ST_P="  ● login  ● failed  ● 10+ failures"
		;;
	*)
		ST_C="  ${GR}●${R}${DI} rule  ${R}${YE}●${R}${DI} NOPASSWD  ${R}${DI}○ defaults / alias${R}"
		ST_P="  ● rule  ● NOPASSWD  ○ defaults / alias"
		;;
	esac
}

sheet_counts() {
	local i a=0 l=0 q=0
	case $SHEET in
	0)
		for ((i = 0; i < ${#U_NAME[@]}; i++)); do
			((U_HUMAN[i] || SHOW_SYS)) || continue
			[[ -n ${U_SUDO[$i]} ]] && ((U_LIM[i] == 0)) && a=$((a + 1))
			((U_LIM[i] >= 2)) && q=$((q + 1))
			[[ ${U_STATE[$i]} == locked || ${U_STATE[$i]} == expired || ${U_STATE[$i]} == disabled ]] && l=$((l + 1))
		done
		CNP="${COUNT} shown  ·  ${a} admin"
		((q)) && CNP+=" + ${q} unsure"
		((l)) && CNP+="  ·  ${l} locked"
		;;
	3)
		for ((i = 0; i < ${#L_KIND[@]}; i++)); do [[ ${L_KIND[$i]} == fail ]] && a=$((a + L_N[i])); done
		CNP="${COUNT} shown  ·  ${a} failures"
		;;
	*) CNP="${COUNT} shown" ;;
	esac
}

header_right2() { # cols -> H2 / H2P
	local w c=$GR
	case $ST in
	pending)
		H2P="accounts …"
		H2="${DI}${H2P}${R}"
		return
		;;
	error)
		H2P="error"
		H2="${RE}${H2P}${R}"
		return
		;;
	esac
	if [[ $UOS == windows ]]; then
		if ((ADMIN)); then w=admin; else w="not elevated" c=$YE; fi
	elif ((IS_ROOT)); then
		w=root
	elif [[ -n $SUDO ]]; then
		w=sudo
	else
		w="read-only" c=$YE
	fi
	((SUDO_SCAN)) && [[ $w == sudo ]] && w="sudo · read as root"
	H2P="$UOS · $TOOLSET  ·  $w"
	((${#H2P} > ${1:-80} / 2)) && H2P="$UOS  ·  $w"
	H2="${DI}${H2P%"$w"}${R}${c}${w}${R}"
}

empty_msg() {
	case $ST in
	pending) EMSG="reading accounts…" ;;
	error) EMSG="${ST_ERR:-could not read the accounts}" ;;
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
	nt_net)
		shift
		set -- net "$@"
		;;
	esac
	SHOWN=$pre
	for w in "$@"; do
		case $w in
		*[[:space:]\"\'\$\>\<\|\;\&\*]* | "") SHOWN+="'${w//\'/\'\\\'\'}' " ;;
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
		"${B}← →${R} ${DI}/${R} ${B}Tab${R}      switch sheet (or ${B}1${R}–${B}5${R})"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R} ${DI}·${R} ${B}S${R}          refresh ${DI}·${R} rescan as root (sudo)"
		""
		"${A}users${R}          ${B}i${R} new ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}d${R} delete ${DI}·${R} ${B}n${R} rename"
		"               ${B}t${R} lock/unlock ${DI}·${R} ${B}A${R} sudo ${DI}·${R} ${B}K${R} add SSH key"
		"               ${B}P${R} password ${DI}·${R} ${B}W${R} must change ${DI}·${R} ${B}E${R} expiry"
		"               ${B}p${R} show system accounts"
		"${A}groups${R}         ${B}i${R} new ${DI}·${R} ${B}e${R} members ${DI}·${R} ${B}n${R} rename ${DI}·${R} ${B}d${R} delete"
		"${A}logins${R}         ${B}i${R} ban the address"
		"${A}keys${R}           ${B}i${R} add ${DI}·${R} ${B}t${R} on/off ${DI}·${R} ${B}e${R} options ${DI}·${R} ${B}d${R} remove"
		"${A}logins${R}         ${B}v${R} log lines ${DI}·${R} ${B}L${R} the whole auth log"
		"${A}sudo${R}           ${B}i${R} new rule ${DI}·${R} ${B}e${R} visudo ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}T${R} check"
		"${A}guards${R}         root, you, the last admin and your session's key"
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

# --- Action helpers ---------------------------------------------------------
us_pre() { # 0 when an action may start
	if [[ $ST != ok ]]; then
		toast "accounts are not read yet — press r" "$YE"
		return 1
	fi
	action_busy && return 1
	return 0
}

us_can_change() { # 0 when this shell may change accounts (else a toast)
	if us_win; then
		((ADMIN)) && return 0
		toast "needs an elevated Git Bash (Run as administrator)" "$YE"
		return 1
	fi
	((IS_ROOT)) && return 0
	[[ -n $SUDO ]] && return 0
	toast "needs root: run as root or install sudo" "$YE"
	return 1
}

us_x() { # cmd... : print and run it as root (Windows: as is) -> RC
	if us_win; then run_shown "$@"; else run_shown as_root "$@"; fi
}

us_cancel() { # [message] [toast]
	printf '\n  %s\n' "${1:-cancelled — nothing changed.}"
	term_close "${2:-cancelled}"
}

us_guard() { # user verb -> 0 allowed; GW = why not
	GW=""
	us_uidx "$1" || {
		GW="no account named $1"
		return 1
	}
	local i=$UI
	case $2 in
	delete | lock | rename | revoke | expire)
		if [[ ${U_UID[$i]} == 0 ]]; then
			GW="root is protected"
			return 1
		fi
		if [[ $1 == "$OP" || $1 == "$ME" ]]; then
			GW="that is you — it would lock you out"
			return 1
		fi
		if ((U_ADMIN[i])); then
			us_admins_but "$1"
			if ((NADM == 0)); then
				GW="the only admin that can log in — give someone else sudo first"
				return 1
			fi
		fi
		;;
	esac
	return 0
}

us_name_ok() { # name -> 0 when usable as a new account or group name (else NW = why)
	NW=""
	if us_win; then
		[[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,19}$ ]] || NW="1–20 letters, digits, . _ -"
	else
		[[ $1 =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || NW="lower case letters, digits, _ and -; max 32; not starting with a digit"
	fi
	[[ -z $NW ]]
}

us_sel_user() { # -> SU (the selected account on USERS); 1 when none
	((SHEET == 0)) || return 1
	sel_gi || return 1
	SU=${U_NAME[$GI]}
	UI=$GI
}

us_is_bb() { [[ $TOOLSET == busybox ]]; }

us_ak_path() { # user -> AKP, the authorized_keys file sshd reads for that account
	local u=$1 h t v j
	AKP=""
	if us_win; then
		if [[ $u == Administrators ]]; then
			AKP="${PROGRAMDATA:-C:/ProgramData}/ssh/administrators_authorized_keys"
		else
			AKP="$HOME/.ssh/authorized_keys"
		fi
		return 0
	fi
	us_uidx "$u" || return 1
	h=${U_HOME[$UI]}
	t=".ssh/authorized_keys"
	for ((j = 0; j < ${#H_KEY[@]}; j++)); do
		case ${H_KEY[$j]} in [Aa]uthorized[Kk]eys[Ff]ile)
			v=${H_VAL[$j]%% *}
			[[ $v != none && -n $v ]] && t=$v
			;;
		esac
	done
	t=${t//%h/$h}
	t=${t//%u/$u}
	t=${t//%%/%}
	[[ $t == /* ]] || t="$h/$t"
	AKP=$t
}

# Who writes an account's key file: never root inside a folder that the account controls.
# A link put there between a check and the write would send root to any file, so the
# account itself does the work, with its own rights; what it cannot do is refused.
# No single quote may stand in these scripts. Exit 3: refused, 4: no such file.
# shellcheck disable=SC2016
US_AK_SH='
	umask 077
	op=$1 me=$2 p=$3 f=$3 t= n=0
	no() { echo "refused: $1" >&2; exit 3; }
	[ "$(id -u)" = "$me" ] || no "this does not run as uid $me"
	while [ -L "$f" ]; do
		n=$((n + 1))
		[ $n -le 20 ] || no "$p: too many links"
		l=$(readlink "$f") || exit 1
		case $l in /*) f=$l ;; *) f=${f%/*}/$l ;; esac
	done
	d=${f%/*}
	a=$d
	while [ ! -e "$a" ] && [ -n "$a" ]; do a=${a%/*}; done
	[ -x "${a:-/}" ] || no "the account may not enter $a"
	if [ -e "$f" ]; then
		[ -f "$f" ] || no "$f is no plain file"
		[ -r "$f" ] || no "the account cannot read $f, so its keys do not work either: chown it to the account"
	fi
	case $op in
	read)
		[ -e "$f" ] || exit 4
		cat "$f"
		;;
	write) # stamp bytes sum
		if [ ! -d "$d" ]; then
			[ -d "$a" ] && [ -w "$a" ] || no "the account may not make $d (it cannot write in ${a:-/})"
			mkdir -p "$d" || exit 1
		fi
		case $d in */.ssh) chmod 700 "$d" 2>/dev/null ;; esac
		[ -w "$d" ] || no "the account may not write in $d: chown it to the account"
		gone() { [ -z "$t" ] || rm -f "$t"; }
		trap gone EXIT
		trap "exit 1" HUP INT TERM
		t=$(mktemp "$d/.toolbox.XXXXXX") || exit 1
		cat >"$t" || exit 1
		[ "$(($(wc -c <"$t")))" = "$5" ] || no "the new text did not arrive whole"
		s=none
		[ ! -e "$f" ] || s=$(printf %s "$(cat "$f")" | cksum)
		[ "$6" = any ] || [ "$s" = "$6" ] || no "$p changed meanwhile: press r and try again"
		if [ -e "$f" ]; then
			b=$p.bak-$4
			while [ -e "$b" ] || [ -L "$b" ]; do b=$b-2; done
			cat "$f" >"$b" || { rm -f "$b"; no "no backup could be made"; }
		fi
		mv -f "$t" "$f" || exit 1
		t=
		! command -v restorecon >/dev/null 2>&1 || restorecon "$d" "$f" >/dev/null 2>&1
		[ -z "${b:-}" ] || echo "backup: ${b##*/} (newest 5 kept)"
		ls -1t "$p".bak-* 2>/dev/null | tail -n +6 | while IFS= read -r x; do rm -f "$x"; done
		exit 0
		;;
	esac
'

# As root: become that account for one script. Its own programs may trace ours, so
# it gets no terminal, no open file and nothing of our environment.
# shellcheck disable=SC2016
US_AS_SH='
	s=$1 o=$2 n=$3 g=$4 u=$5
	shift 5
	PATH=/usr/sbin:/usr/bin:/sbin:/bin
	export PATH
	if [ "$(uname)" = Darwin ]; then set -- sudo -n -u "#$n" sh -c "$s" sh "$o" "$n" "$@"
	elif setpriv --reuid="$n" --regid="$g" --init-groups true 2>/dev/null; then
		set -- setpriv --reuid="$n" --regid="$g" --init-groups sh -c "$s" sh "$o" "$n" "$@"
	else set -- su -s /bin/sh -c "$s" "$u" sh "$o" "$n" "$@"; fi
	! command -v timeout >/dev/null 2>&1 || set -- timeout -s KILL 30 "$@"
	! command -v setsid >/dev/null 2>&1 || set -- setsid "$@"
	set -- env -i PATH="$PATH" "$@"
	if [ "$o" = read ]; then exec </dev/null; fi
	out=$("$@" 2>&1 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-)
	rc=$?
	if [ "$o" = read ] && [ $rc = 0 ]; then
		printf %s "$out"
		exit 0
	fi
	[ -z "$out" ] || printf "%s\n" "$out" | LC_ALL=C tr -d "\000-\010\013-\037\177" >&2
	[ $rc != 137 ] || echo "stopped: it took too long" >&2
	exit $rc
'

us_root_way() { # path -> 0 when nobody but root can change the way to it, else AK_WHY ; reads only
	AK_WHY=$(as_root sh -c "$WF_SH" sh may "$1" 2>&1) && return 0
	AK_WHY=${AK_WHY#refused: }
	return 1
}

us_ak_by() { # user file -> AK_BY (me, root, file = lib/files.sh as root, as = the account), AK_UID ; 1 + AK_WHY
	local d=${2%/*}
	AK_BY=me AK_WHY=""
	us_win && return 0
	AK_UID=$(id -u "$1" 2>/dev/null)
	if [[ ! $AK_UID =~ ^[0-9]+$ || $2 != /* ]]; then
		AK_WHY="there is no account $1"
		return 1
	fi
	if [[ $AK_UID == "$EUID" && $AK_UID != 0 ]]; then
		while [[ -n $d && ! -e $d ]]; do d=${d%/*}; done
		[[ -w ${d:-/} ]] && return 0
	fi
	if [[ $EUID != 0 && -z $SUDO ]]; then
		AK_WHY="this needs root"
		return 1
	fi
	# Only where nobody but root can change the way to the file may root write.
	if us_root_way "$2"; then
		AK_BY=file
		[[ $AK_UID == 0 ]] && AK_BY=root
	elif [[ $AK_UID == 0 ]]; then
		return 1
	elif [[ $AK_UID != "$EUID" ]]; then AK_BY=as; fi
	return 0
}

us_ak_sh() { # op user file args… : US_AK_SH as the one us_ak_by found
	local op=$1 u=$2 g
	[[ $op == read || -z $GATE ]] || return 1
	shift 2
	case $AK_BY in
	me) sh -c "$US_AK_SH" sh "$op" "$AK_UID" "$@" ;;
	root) as_root sh -c "$US_AK_SH" sh "$op" 0 "$@" ;;
	as)
		g=$(id -g "$u") || return 1
		as_root sh -c "$US_AS_SH" sh "$US_AK_SH" "$op" "$AK_UID" "$g" "$u" "$@"
		;;
	esac
}

us_ak_read() { # user file -> AKL (its lines; empty when it does not exist), AK_SUM ; 1 = not readable, said
	local c="" line rc=0
	AKL=() AK_SUM=none
	if us_win; then
		[[ -r $2 ]] && c=$(<"$2")
	else
		if ! us_ak_by "$1" "$2"; then
			rc=3
			printf '  %srefused: %s%s\n' "$RE" "$AK_WHY" "$R"
		elif [[ $AK_BY == file ]]; then c=$(wf_in "$2") || rc=$?; else c=$(us_ak_sh read "$1" "$2") || rc=$?; fi
		if ((rc && rc != 4)); then
			printf '  %s%s cannot be read: nothing was written.%s\n' "$RE" "$2" "$R"
			cli_done 1
			return 1
		fi
		((rc)) || AK_SUM=$(printf '%s' "$c" | cksum)
	fi
	[[ -n $c ]] || return 0
	while IFS= read -r line; do AKL+=("${line%$'\r'}"); done <<<"$c"
}

us_ak_text() { ((${#AKL[@]} == 0)) || printf '%s\n' "${AKL[@]}"; }

us_ak_put() { # user file stamp
	local LC_ALL=C t
	t=$(us_ak_text && printf x)
	us_ak_text | us_ak_sh write "$1" "$2" "$3" $((${#t} - 1)) "$AK_SUM"
}

us_ak_win() { # file stamp
	local d=${1%/*} t
	[[ -z $GATE ]] || return 1
	mkdir -p -- "$d" && chmod 700 "$d" 2>/dev/null
	[[ ! -e $1 ]] || cp -p -- "$1" "$1.bak-$2" || return 1
	t=$(mktemp "${TMPDIR:-/tmp}/us-ak.XXXXXX") || return 1
	us_ak_text >"$t" && run_shown cp -- "$t" "$1"
	rm -f -- "$t"
	((RC == 0)) || return 1
	[[ ! -e $1.bak-$2 ]] || printf '  %sbackup: %s.bak-%s (newest 5 kept)%s\n' "$DI" "${1##*/}" "$2" "$R"
	sh -c 'ls -1t "$1".bak-* 2>/dev/null | tail -n +6 | while IFS= read -r x; do rm -f -- "$x"; done' sh "$1"
}

us_ak_write() { # user file : AKL -> the file as us_ak_read found it (backup kept, 0600, .ssh 0700)
	local u=$1 f=$2 st s rc=0
	gate "write $f" || return 1
	st=$(date +%Y%m%d-%H%M%S)
	if us_win; then
		us_ak_win "$f" "$st"
		return
	fi
	us_ak_by "$u" "$f" || {
		printf '  %srefused: %s%s\n' "$RE" "$AK_WHY" "$R"
		cli_done 1
		return 1
	}
	if [[ $AK_BY != file ]]; then
		SHOWN_AS="write $f"
		[[ $AK_BY == as ]] && SHOWN_AS+=" (as $u)"
		run_shown us_ak_put "$u" "$f" "$st"
		return
	fi
	# A folder of root, for example /etc/ssh/keys.
	s=$(wf_in "$f") || rc=$?
	if ((rc == 4)); then s=none; elif ((rc)); then return 1; else s=$(printf '%s' "$s" | cksum); fi
	if [[ $AK_SUM != any && $s != "$AK_SUM" ]]; then
		printf '  %s%s changed meanwhile — press r and try again.%s\n' "$YE" "$f" "$R"
		cli_done 1
		return 1
	fi
	WF_DIR=${f%/*}
	WF_DIR=$US_BACKUPS/${WF_DIR//\//%}
	wf_new < <(us_ak_text) || return 1
	rc=0
	wf_put "$TMPF" "$f" || rc=1
	rm -f -- "$TMPF"
	[[ $rc == 1 || -z $WF_MADE ]] || printf '  %sbackup: %s%s\n' "$DI" "$WF_MADE" "$R"
	return $rc
}

us_key_parse() { # a key line, or the path of a .pub file -> KLINE (type key comment), KFP; 1 + KERR
	local a=$1 line tmp
	KLINE="" KFP="" KERR=""
	a=${a#[\"\']}
	a=${a%[\"\']}
	[[ $a == "~/"* ]] && a="$HOME/${a#\~/}"
	if [[ -n $a && -f $a && -r $a ]]; then
		while IFS= read -r line || [[ -n $line ]]; do
			line=${line%$'\r'}
			[[ -n $line && $line != \#* ]] && a=$line && break
		done <"$a"
	fi
	sk_ksplit "$a"
	if ! sk_ktype "$KT" || [[ -z $KB ]]; then
		KERR='not an SSH public key (expected e.g. "ssh-ed25519 AAAA… comment")'
		return 1
	fi
	if command -v ssh-keygen >/dev/null 2>&1; then
		tmp=$(mktemp "${TMPDIR:-/tmp}/us-key.XXXXXX") || {
			KERR="cannot write a temporary file"
			return 1
		}
		printf '%s %s\n' "$KT" "$KB" >"$tmp"
		read -r _ KFP _ < <(ssh-keygen -l -f "$tmp" 2>/dev/null)
		rm -f -- "$tmp"
		if [[ -z $KFP ]]; then
			KERR="ssh-keygen cannot read that key — damaged or truncated?"
			return 1
		fi
	fi
	KLINE="$KT $KB${KC:+ $KC}"
}

us_key_told() { # what us_key_parse found, for the page
	[[ -n $KFP ]] && printf '  %s%s%s\n' "$DI" "$KFP" "$R"
	[[ $KT == ssh-dss ]] && printf '  %sDSA keys are refused by current OpenSSH — use ed25519.%s\n' "$YE" "$R"
	return 0
}

key_add_live() { # form hook: the address list only when it is used
	case $kres in "from addresses" | both) form_off kfrom 0 ;; *) form_off kfrom 1 ;; esac
}

key_add_check() { # form check -> KLINE, KOPTS
	local v
	if ! us_uidx "$u" && [[ $u != Administrators ]]; then
		form_bad u "no account named $u"
		return 1
	fi
	if [[ $u != "$ME" && $u != Administrators && -z $SUDO ]] && ((! IS_ROOT && ! ADMIN)); then
		form_bad u "another account's keys need root"
		return 1
	fi
	us_key_parse "$key" || {
		form_bad key "$KERR"
		return 1
	}
	KOPTS=""
	case $kres in "from addresses" | both)
		v=${kfrom//\"/}
		[[ -n $v ]] || {
			form_bad kfrom "which addresses may use the key?"
			return 1
		}
		KOPTS="from=\"$v\""
		;;
	esac
	case $kres in "no forwarding" | both) KOPTS="${KOPTS:+$KOPTS,}restrict" ;; esac
	if [[ -n $kexp ]]; then
		dt_from_iso "$kexp" || {
			form_bad kexp "\"$kexp\" is not a date (YYYY-MM-DD)"
			return 1
		}
		KOPTS="${KOPTS:+$KOPTS,}expiry-time=\"${kexp//-/}\""
	fi
	return 0
}

us_ak_add() { # user line : append a key line to the account's file
	local u=$1 line=$2 l
	us_ak_path "$u" || return 1
	us_ak_read "$u" "$AKP" || return 1
	sk_ksplit "$line"
	local b=$KB
	for l in ${AKL[@]+"${AKL[@]}"}; do
		sk_ksplit "${l#'#~ '}"
		if [[ $KB == "$b" ]]; then
			printf '\n  %sThat key is already in %s.%s\n' "$YE" "$AKP" "$R"
			return 2
		fi
	done
	AKL+=("$line")
	us_ak_write "$u" "$AKP"
}

us_key_session() { # key index -> 0 when removing/disabling it may cut this session (asks)
	local i=$1 a
	if [[ -n $SESS_FP && ${K_FP[$i]} == "$SESS_FP" ]]; then
		toast "your current SSH session logged in with this key — refused" "$RE"
		return 0
	fi
	return 1
}

us_key_unknown_session() { # key index -> 0 when the typed confirmation was given (or not needed)
	local i=$1 a
	if [[ -n ${SSH_CONNECTION:-} && -z $SESS_FP && ${K_USER[$i]} == "$OP" ]]; then
		printf '  %sYou are logged in over SSH and the key your session used is unknown%s\n' "$YE" "$R"
		printf '  %s(the auth log is not readable). This may be it.%s\n' "$YE" "$R"
		ask a "  Type the account name ($OP) to go ahead: "
		[[ $a == "$OP" ]] || return 1
	fi
	return 0
}

us_key_line_ok() { # key index -> 0 when the file still holds the scanned line (AKL loaded)
	local i=$1 n=$((K_LINE[$1] - 1))
	us_ak_read "${K_USER[$i]}" "${K_FILE[$i]}" || return 1
	((n >= 0 && n < ${#AKL[@]})) && [[ ${AKL[$n]} == "${K_RAW[$i]}" ]] && return 0
	printf '\n  %s%s changed since the scan — press r and try again.%s\n' "$YE" "${K_FILE[$i]}" "$R"
	return 1
}

us_sudo_undo() { # file old-copy : the state before us_sudo_install ("" = there was no file)
	if [[ -n $2 ]]; then
		run_shown as_root mv -f -- "$2" "$1" && printf '  %sthe previous %s is back.%s\n' "$YE" "$1" "$R"
	else
		run_shown as_root rm -f -- "$1" && printf '  %s%s removed again.%s\n' "$YE" "$1" "$R"
	fi
}

us_sudo_install() { # file-name rule-line : checked with visudo, installed 0440, rolled back on failure
	local name=$1 rule=$2 tmp t="/etc/sudoers.d/$1" old=""
	if ((! HAS_VISUDO)); then
		printf '\n  %svisudo not found — not installing an unchecked sudoers file.%s\n' "$RE" "$R"
		return 1
	fi
	tmp=$(mktemp "${TMPDIR:-/tmp}/us-sudo.XXXXXX") || return 1
	printf '# written by cli-toolbox users\n%s\n' "$rule" >"$tmp"
	printf '\n  %s%s%s\n\n' "$TX" "$rule" "$R"
	if ! run_read as_root visudo -c -f "$tmp"; then
		rm -f -- "$tmp"
		printf '  %sThe rule does not parse — nothing installed.%s\n' "$RE" "$R"
		return 1
	fi
	if [[ $rule == *NOPASSWD* ]]; then
		printf '  %sNOPASSWD: whoever gets into this account can use this rule without a password.%s\n' "$YE" "$R"
		confirm_yes "  Install it? [y/N] " || {
			rm -f -- "$tmp"
			printf '  nothing installed.\n'
			return 1
		}
	fi
	if as_root test -e "$t" || as_root test -L "$t"; then
		printf '  %s%s exists already:%s\n\n' "$YE" "$t" "$R"
		as_root cat -- "$t" 2>/dev/null | LC_ALL=C tr -d '\000-\010\013-\037\177' | sed 's/^/    /'
		printf '\n'
		confirm_yes "  Replace it with the new rule? [y/N] " || {
			rm -f -- "$tmp"
			printf '  nothing changed — another file name keeps both rules.\n'
			return 1
		}
		# sudo ignores drop-ins with a dot in the name, so the copy grants nothing.
		old=$t.toolbox-old
		run_shown as_root cp -p -- "$t" "$old" || {
			rm -f -- "$tmp"
			return 1
		}
	fi
	run_shown as_root mkdir -p /etc/sudoers.d &&
		run_shown as_root cp -- "$tmp" "$t" &&
		run_shown as_root chmod 0440 "$t" &&
		run_shown as_root chown 0:0 "$t" || {
		rm -f -- "$tmp"
		us_sudo_undo "$t" "$old"
		return 1
	}
	rm -f -- "$tmp"
	if ! run_read as_root visudo -c; then
		printf '  %sThe sudoers configuration failed its check.%s\n' "$RE" "$R"
		us_sudo_undo "$t" "$old"
		return 1
	fi
	[[ -z $old ]] || run_shown as_root rm -f -- "$old"
	if ((SUDOERS_OK)); then
		local r inc=0
		for ((r = 0; r < ${#R_KIND[@]}; r++)); do
			[[ ${R_KIND[$r]} == include && ${R_TEXT[$r]} == *sudoers.d* ]] && inc=1
		done
		((inc)) || printf '  %s/etc/sudoers has no includedir for sudoers.d — the rule will not apply until it does.%s\n' "$YE" "$R"
	fi
	((HAS_SUDO)) || printf '  %ssudo is not installed — the rule applies once it is.%s\n' "$YE" "$R"
	return 0
}

us_rule_grants() { # rule-index user -> 0 when that rule may apply to the user here
	((R_HOST[$1] == 1)) && return 1
	us_uidx "$2" || return 1
	us_who_in "${R_WHO[$1]}" "$2" "${U_GROUPS[$UI]}"
}

us_sudo_without_file() { # user file -> 0 when the user keeps full sudo without that file
	local u=$1 f=$2 r g
	us_uidx "$u" || return 1
	[[ ${U_UID[$UI]} == 0 ]] && return 0
	for ((r = 0; r < ${#R_KIND[@]}; r++)); do
		[[ ${R_KIND[$r]} == rule && ${R_FILE[$r]} != "$f" ]] || continue
		((R_HOST[r] == 0)) || continue # only a rule surely for this host keeps sudo
		us_rule_grants "$r" "$u" && us_rule_full "$r" && return 0
	done
	return 1
}

# --- Users ----------------------------------------------------------------------
us_shell_ok() { # path : an installed login shell
	[[ -x $1 ]] || return 1
	[[ ! -r /etc/shells || $1 == */nologin || $1 == */false ]] || grep -qx -- "$1" /etc/shells
}

user_new_live() { # form hook: a key only when one is used to log in
	if [[ $auth == password ]]; then form_off key 1; else form_off key 0; fi
}

user_new_check() { # form check -> KLINE ("" = no key)
	local g
	us_name_ok "$name" || {
		form_bad name "$NW"
		return 1
	}
	if us_uidx "$name"; then
		form_bad name "$name already exists"
		return 1
	fi
	KLINE="" KFP="" KT=""
	us_win && return 0
	us_shell_ok "$sh" || {
		form_bad sh "$sh is not an installed login shell (see /etc/shells)"
		return 1
	}
	[[ -z $home || $home == /* ]] || {
		form_bad home "an absolute path"
		return 1
	}
	for g in $grps; do
		us_gidx "$g" || {
			form_bad grps "no such group: $g"
			return 1
		}
	done
	if [[ $auth != password && -n $key ]]; then
		us_key_parse "$key" || {
			form_bad key "$KERR"
			return 1
		}
	fi
	return 0
}

user_new() {
	us_can_change || return
	local name gec sh home="" grps="" g a auth=password sudo key="" kl="" live="" base=/home
	term_open "New user"
	form_new
	form_add name "account name" text
	form_add gec "full name" text "" "optional"
	if us_win; then
		form_add sudo Administrator yn n
		form_note "net asks for the password next."
	else
		sh=/bin/sh live=user_new_live
		[[ -x /bin/bash ]] && sh=/bin/bash
		[[ $UOS == macos ]] && sh=/bin/zsh base=/Users
		form_add sh "login shell" text "$sh" "one of the shells in /etc/shells"
		form_add home "home folder" text "" "empty = $base/<account name>"
		form_add grps "extra groups" text "" "space separated, optional"
		form_add sudo "sudo rights" yn n
		form_add auth "log in with" pick "key only" "" "key only|password|both"
		form_add key "public key" text "" "paste the line or a .pub path; empty = add one later with K"
	fi
	form_run Continue user_new_check $live || {
		term_close "new user cancelled"
		return
	}
	gec=${gec//[:,]/ }
	kl=$KLINE
	if us_win; then
		if ! confirm_yes "  Create $name? (net asks for the password) [y/N] "; then
			us_cancel
			return
		fi
		if [[ -n $gec ]]; then
			us_x nt_net user "$name" '*' /add "/fullname:$gec" || {
				term_close "could not create $name" "$RE"
				return
			}
		else
			us_x nt_net user "$name" '*' /add || {
				term_close "could not create $name" "$RE"
				return
			}
		fi
		[[ $sudo == y ]] && us_x nt_net localgroup Administrators "$name" /add
		term_close "$name created" "$GR"
		return
	fi
	home=${home:-$base/$name}
	us_key_told
	[[ $auth != password && -z $kl ]] && printf '  %sNo key given — add one later with K.%s\n' "$DI" "$R"
	if ! confirm_yes "  Create $name? [y/N] "; then
		us_cancel
		return
	fi
	printf '\n'
	local -a cmd
	case $TOOLSET in
	shadow)
		cmd=(useradd -m -d "$home" -s "$sh")
		[[ -n $gec ]] && cmd+=(-c "$gec")
		a=""
		for g in $grps; do a+="${a:+,}$g"; done
		[[ -n $a ]] && cmd+=(-G "$a")
		us_x "${cmd[@]}" "$name" || {
			term_close "could not create $name" "$RE"
			return
		}
		;;
	busybox)
		cmd=(adduser -D -h "$home" -s "$sh")
		[[ -n $gec ]] && cmd+=(-g "$gec")
		us_x "${cmd[@]}" "$name" || {
			term_close "could not create $name" "$RE"
			return
		}
		for g in $grps; do us_x addgroup "$name" "$g"; done
		;;
	dscl)
		cmd=(sysadminctl -addUser "$name" -shell "$sh" -home "$home")
		[[ -n $gec ]] && cmd+=(-fullName "$gec")
		[[ $auth != "key only" ]] && cmd+=(-password -)
		us_x "${cmd[@]}" || {
			term_close "could not create $name" "$RE"
			return
		}
		for g in $grps; do us_x dseditgroup -o edit -a "$name" -t user "$g"; done
		;;
	*)
		us_cancel "no useradd/adduser on this system." "cannot create users here"
		return
		;;
	esac
	if [[ $auth != "key only" && $TOOLSET != dscl ]]; then
		us_x passwd "$name"
	elif [[ $auth == "key only" ]]; then
		# "!" reads as locked to sshd without PAM (Alpine): "*" = no password, not locked.
		if [[ $TOOLSET == shadow ]]; then
			us_x usermod -p '*' "$name"
		elif [[ $TOOLSET == busybox ]]; then
			us_x sh -c 'printf "%s:*\n" "$1" | chpasswd -e' sh "$name"
		fi
	fi
	U_NAME+=("$name") U_HOME+=("$home") U_GID+=("") U_UID+=("")
	[[ $sudo == y ]] && us_grant "$name" quick
	[[ -n $kl ]] && us_ak_add "$name" "$kl"
	term_close "$name created" "$GR"
}

user_edit_check() { # form check -> add, del (groups) ; leaving an admin group is a revoke: guard it
	local g
	if [[ $sh != "${U_SHELL[$i]}" && ! -x $sh ]]; then
		form_bad sh "$sh does not exist"
		return 1
	fi
	if [[ $home != "${U_HOME[$i]}" && $home != /* ]]; then
		form_bad home "an absolute path"
		return 1
	fi
	add="" del=""
	for g in $grps; do
		case $g in
		-*)
			g=${g#-}
			if us_gidx "$g" && [[ -n ${G_SUDO[$GX]} ]] && ! us_guard "$u" revoke; then
				form_bad grps "not leaving $g: $GW"
				return 1
			fi
			del+="$g "
			;;
		*)
			g=${g#+}
			us_gidx "$g" || {
				form_bad grps "no group $g"
				return 1
			}
			add+="$g "
			;;
		esac
	done
	return 0
}

user_edit() { # every field on one page; only what changed is applied
	us_sel_user || return
	us_can_change || return
	local u=$SU i=$UI g add="" del="" cur="" n=0 bad=0
	local sh=${U_SHELL[$i]} gec=${U_GECOS[$i]%%,*} home=${U_HOME[$i]} grps="" gec0
	gec0=$gec
	for g in ${U_GROUPS[$i]}; do
		us_gidx "$g" && [[ ${G_GID[$GX]} == "${U_GID[$i]}" && $UOS != windows ]] && continue
		cur+="$g "
	done
	term_open "Edit user — $u"
	form_new
	if us_is_bb; then
		form_note "BusyBox has no usermod: only group membership can change here."
	else
		form_add gec "full name" text "$gec"
		if ! us_win; then
			form_add sh "login shell" text "$sh"
			[[ $UOS == macos ]] || form_add home "home folder" text "$home" "a new path moves the folder there"
		fi
	fi
	form_add grps "groups +/-" text "" "+group to add, -group to remove, space separated"
	form_note "groups now: ${cur:-none}"
	form_run Continue user_edit_check || {
		term_close "edit cancelled"
		return
	}
	gec=${gec//[:,]/ }
	if [[ $home != "${U_HOME[$i]}" ]]; then
		confirm_yes "  Move ${U_HOME[$i]} to $home? [y/N] " || {
			us_cancel
			return
		}
		n=1
		us_x usermod -d "$home" -m "$u" || bad=1
	fi
	if [[ $sh != "${U_SHELL[$i]}" ]]; then
		n=1
		if [[ $UOS == macos ]]; then us_x chsh -s "$sh" "$u"; else us_x usermod -s "$sh" "$u"; fi || bad=1
	fi
	if [[ $gec != "$gec0" ]]; then
		n=1
		if us_win; then
			us_x nt_net user "$u" "/fullname:$gec"
		elif [[ $UOS == macos ]]; then
			us_x dscl . -create "/Users/$u" RealName "$gec"
		else
			us_x usermod -c "$gec" "$u"
		fi || bad=1
	fi
	for g in $add; do n=1 && { us_grp_add "$u" "$g" || bad=1; }; done
	for g in $del; do n=1 && { us_grp_del "$u" "$g" || bad=1; }; done
	if ((! n)); then
		us_cancel "unchanged." "$u unchanged"
	elif ((bad)); then
		term_close "$u: a change failed — see the output" "$RE"
	else
		term_close "$u updated" "$GR"
	fi
}

us_grp_add() { # user group
	case $TOOLSET in
	shadow) us_x usermod -aG "$2" "$1" ;;
	busybox) us_x addgroup "$1" "$2" ;;
	dscl) us_x dseditgroup -o edit -a "$1" -t user "$2" ;;
	net) us_x nt_net localgroup "$2" "$1" /add ;;
	esac
}

us_grp_del() { # user group
	case $TOOLSET in
	shadow)
		if command -v gpasswd >/dev/null 2>&1; then us_x gpasswd -d "$1" "$2"; else us_x deluser "$1" "$2"; fi
		;;
	busybox) us_x delgroup "$1" "$2" ;;
	dscl) us_x dseditgroup -o edit -d "$1" -t user "$2" ;;
	net) us_x nt_net localgroup "$2" "$1" /delete ;;
	esac
}

user_delete() {
	us_sel_user || return
	if ! us_guard "$SU" delete; then
		toast "$SU: $GW" "$RE"
		return
	fi
	us_can_change || return
	local u=$SU i=$UI a rmh=0 h=${U_HOME[$UI]}
	term_open "Delete user — $u"
	printf '  account : %s\n  home    : %s\n  groups  : %s\n  sudo    : %s\n  keys    : %s\n\n' "$u" "$h" \
		"${U_GROUPS[$i]:--}" "${U_SUDO[$i]:-no}" "${U_KEYS[$i]}"
	ask a "  Type the account name to delete it: "
	[[ $a == "$u" ]] || {
		us_cancel
		return
	}
	if ! us_win; then
		ask a "  Also delete the home folder $h? [y/N] "
		[[ $a == [yY]* ]] && rmh=1
	fi
	printf '\n'
	case $TOOLSET in
	shadow) if ((rmh)); then us_x userdel -r "$u"; else us_x userdel "$u"; fi ;;
	busybox)
		us_x deluser "$u" && ((rmh)) && case $h in /home/?* | /var/home/?*) us_x rm -rf -- "$h" ;; *) printf '  %shome %s left in place (not under /home)%s\n' "$YE" "$h" "$R" ;; esac
		;;
	dscl) if ((rmh)); then us_x sysadminctl -deleteUser "$u"; else us_x sysadminctl -deleteUser "$u" -keepHome; fi ;;
	net) us_x nt_net user "$u" /delete ;;
	esac
	if ((RC)); then
		term_close "could not delete $u" "$RE"
		return
	fi
	# Our own sudoers drop-in for the account goes too.
	if ! us_win && [[ -n $SUDO || $IS_ROOT == 1 ]] && as_root test -e "/etc/sudoers.d/cli-toolbox-$u" 2>/dev/null; then
		us_x rm -f -- "/etc/sudoers.d/cli-toolbox-$u"
	fi
	term_close "$u deleted" "$GR"
}

user_lock() { # t : lock / unlock (Windows: disable / enable)
	us_sel_user || return
	local u=$SU i=$UI left="" st=${U_STATE[$UI]} n=0
	if [[ $st == locked || $st == expired || $st == disabled ]]; then
		us_can_change || return
		term_open "Unlock — $u"
		case $TOOLSET in
		net) us_x nt_net user "$u" /active:yes ;;
		dscl) us_x pwpolicy -u "$u" -enableuser ;;
		busybox) us_x passwd -u "$u" ;;
		*)
			# Locked and expired often come together: clear both.
			case ${U_PW[$i]} in "!" | "!!") ;; "!"* | "?") us_x usermod -U "$u" ;; esac
			if [[ $st == expired || -n ${U_EXP[$i]} ]]; then
				if command -v chage >/dev/null 2>&1; then us_x chage -E -1 "$u"; else us_x usermod -e '' "$u"; fi
			fi
			;;
		esac
		term_close "$u unlocked" "$GR"
		return
	fi
	if ! us_guard "$u" lock; then
		toast "$u: $GW" "$RE"
		return
	fi
	us_can_change || return
	term_open "Lock — $u"
	case $TOOLSET in
	net) us_x nt_net user "$u" /active:no ;;
	dscl) us_x pwpolicy -u "$u" -disableuser ;;
	busybox)
		us_x passwd -l "$u"
		n=$((U_KEYS[i] - U_OFF[i]))
		if ((n > 0)); then
			printf '\n  %sA locked password does not stop SSH keys (BusyBox cannot expire accounts).%s\n' "$YE" "$R"
			if confirm_extra "  Leave its $n key(s) working (No turns them off, #~, reversible)? [y/N] "; then
				left=" — its SSH keys still work"
			else
				us_keys_all_off "$u"
			fi
		fi
		;;
	*)
		us_x usermod -L "$u"
		printf '\n  %sA locked password does not stop SSH key logins.%s\n' "$DI" "$R"
		if confirm_extra "  Leave its SSH keys working (No also expires the account)? [y/N] "; then
			left=" — its SSH keys still work"
		else
			us_x usermod -e 1 "$u"
		fi
		;;
	esac
	if [[ -n $left ]]; then term_close "$u locked$left" "$YE"; else term_close "$u locked" "$GR"; fi
}

us_keys_all_off() { # user : every active key of the account gets the #~ marker
	local u=$1 j f="" n
	for ((j = 0; j < ${#K_USER[@]}; j++)); do
		[[ ${K_USER[$j]} == "$u" ]] && f=${K_FILE[$j]} && break
	done
	[[ -n $f ]] || return 0
	us_ak_read "$u" "$f" || return 1
	for ((n = 0; n < ${#AKL[@]}; n++)); do
		sk_ksplit "${AKL[$n]}"
		sk_ktype "$KT" && AKL[n]="#~ ${AKL[$n]}"
	done
	us_ak_write "$u" "$f"
}

us_grant() { # user [quick] : sudo / admin rights
	local u=$1 a g=$ADMIN_GRP
	case $UOS in
	windows)
		us_x nt_net localgroup Administrators "$u" /add
		return
		;;
	macos)
		us_x dseditgroup -o edit -a "$u" -t user admin
		return
		;;
	esac
	a=g
	if [[ $2 != quick ]]; then
		printf '  %sHow should %s get sudo?%s\n' "$DI" "$u" "$R"
		[[ -n $g ]] && printf '    (g) join the %s group (the usual way)\n' "$g"
		printf '    (r) a rule file /etc/sudoers.d/cli-toolbox-%s (asks for the password)\n' "$u"
		printf '    (n) the same rule with NOPASSWD\n'
		ask a "  choice " "${g:+g}"
		[[ -n $a ]] || a=r
	fi
	[[ -z $g && $a == [gG]* ]] && a=r
	case $a in
	[gG]*)
		us_grp_add "$u" "$g" || return 1
		if ((SUDOERS_OK)); then
			local r ok=0
			for ((r = 0; r < ${#R_KIND[@]}; r++)); do
				[[ ${R_KIND[$r]} == rule && " ${R_WHO[$r]//,/ } " == *" %$g "* ]] && ok=1
			done
			((ok)) || printf '  %sNo rule for %%%s in sudoers — joining it grants nothing until one exists.%s\n' "$YE" "$g" "$R"
		fi
		;;
	[nN]*) us_sudo_install "cli-toolbox-$u" "$u ALL=(ALL:ALL) NOPASSWD: ALL" ;;
	*) us_sudo_install "cli-toolbox-$u" "$u ALL=(ALL:ALL) ALL" ;;
	esac
}

user_sudo() { # A : grant or revoke sudo / admin
	us_sel_user || return
	local u=$SU i=$UI g r f
	if [[ ${U_UID[$i]} == 0 ]]; then
		toast "root has every right already" "$YE"
		return
	fi
	if [[ -z ${U_SUDO[$i]} ]]; then
		us_can_change || return
		term_open "Grant sudo — $u"
		if us_grant "$u"; then term_close "sudo for $u — see above" "$GR"; else term_close "$u did not get sudo — see above" "$YE"; fi
		return
	fi
	if ! us_guard "$u" revoke; then
		toast "$u: $GW" "$RE"
		return
	fi
	us_can_change || return
	term_open "Revoke sudo — $u"
	printf '  now: %s\n\n' "${U_SUDO[$i]}"
	confirm_yes "  Revoke sudo from $u? [y/N] " || {
		us_cancel
		return
	}
	case $UOS in
	windows) us_x nt_net localgroup Administrators "$u" /delete ;;
	macos) us_x dseditgroup -o edit -d "$u" -t user admin ;;
	*)
		for g in ${U_GROUPS[$i]}; do
			us_gidx "$g" || continue
			[[ -n ${G_SUDO[$GX]} ]] && us_grp_del "$u" "$g"
		done
		f="/etc/sudoers.d/cli-toolbox-$u"
		as_root test -e "$f" 2>/dev/null && us_x rm -f -- "$f"
		for ((r = 0; r < ${#R_KIND[@]}; r++)); do
			[[ ${R_KIND[$r]} == rule && ${R_FILE[$r]} != "$f" ]] || continue
			[[ " ${R_WHO[$r]//,/ } " == *" $u "* ]] &&
				printf '  %sstill granted by %s:%s — e on the SUDO sheet edits it%s\n' "$YE" "${R_FILE[$r]}" "${R_LINE[$r]}" "$R"
		done
		;;
	esac
	term_close "sudo revoked for $u" "$GR"
}

user_password() { # P
	us_sel_user || return
	local u=$SU
	[[ $u == "$ME" ]] || us_can_change || return
	term_open "Set password — $u"
	case $TOOLSET in
	net) us_x nt_net user "$u" '*' ;;
	dscl) us_x dscl . -passwd "/Users/$u" ;;
	*) if [[ $u == "$ME" ]]; then run_shown passwd; else us_x passwd "$u"; fi ;;
	esac
	if ((RC)); then term_close "password not changed" "$YE"; else term_close "password set for $u" "$GR"; fi
}

user_force() { # W : must change the password at the next login
	us_sel_user || return
	local u=$SU
	us_can_change || return
	if us_is_bb; then
		toast "BusyBox cannot force a password change" "$YE"
		return
	fi
	term_open "Must change password — $u"
	case $TOOLSET in
	net) us_x nt_net user "$u" /logonpasswordchg:yes ;;
	dscl) us_x pwpolicy -u "$u" -setpolicy "newPasswordRequired=1" ;;
	*) if command -v chage >/dev/null 2>&1; then us_x chage -d 0 "$u"; else us_x passwd -e "$u"; fi ;;
	esac
	term_close "$u must change the password at the next login" "$GR"
}

user_expiry() { # E : account expiry date
	us_sel_user || return
	local u=$SU v
	us_can_change || return
	if us_is_bb || [[ $UOS == macos ]]; then
		toast "account expiry is not available here" "$YE"
		return
	fi
	term_open "Account expiry — $u"
	printf '  now: %s\n' "${U_EXPTXT[$UI]}"
	ask v "  expires on  (YYYY-MM-DD, or never) " never
	if [[ $v == never ]]; then
		if us_win; then us_x nt_net user "$u" /expires:never; else us_x usermod -e '' "$u"; fi
		term_close "$u never expires" "$GR"
		return
	fi
	if ! dt_from_iso "$v"; then
		us_cancel "\"$v\" is not a date." "expiry unchanged"
		return
	fi
	if ((CIV <= TODAY)) && ! us_guard "$u" expire; then
		us_cancel "refused: $GW" "refused: $GW"
		return
	fi
	if us_win; then
		printf '  %snet takes the date in this system'"'"'s format; MM/DD/YYYY is used.%s\n' "$DI" "$R"
		us_x nt_net user "$u" "/expires:${v:5:2}/${v:8:2}/${v:0:4}"
	else
		us_x usermod -e "$v" "$u"
	fi
	term_close "$u expires on $v" "$GR"
}

user_rename() { # n
	us_sel_user || return
	local u=$SU i=$UI v a h=${U_HOME[$UI]} r
	if [[ $TOOLSET != shadow ]]; then
		toast "renaming accounts needs usermod (not on this system)" "$YE"
		return
	fi
	if ! us_guard "$u" rename; then
		toast "$u: $GW" "$RE"
		return
	fi
	us_can_change || return
	term_open "Rename user — $u"
	ask v "  new name  "
	[[ -n $v && $v != "$u" ]] || {
		us_cancel
		return
	}
	us_name_ok "$v" || {
		us_cancel "\"$v\": $NW" "rename cancelled"
		return
	}
	us_uidx "$v" && {
		us_cancel "$v already exists." "rename cancelled"
		return
	}
	local -a cmd=(usermod -l "$v")
	ask a "  Also move the home folder to ${h%/*}/$v? [y/N] "
	[[ $a == [yY]* ]] && cmd+=(-d "${h%/*}/$v" -m)
	us_x "${cmd[@]}" "$u" || {
		term_close "could not rename $u" "$RE"
		return
	}
	if us_gidx "$u" && [[ ${G_GID[$GX]} == "${U_GID[$i]}" ]]; then
		us_x groupmod -n "$v" "$u"
	fi
	for ((r = 0; r < ${#R_KIND[@]}; r++)); do
		[[ ${R_KIND[$r]} == rule && " ${R_WHO[$r]//,/ } " == *" $u "* ]] &&
			printf '  %s%s:%s still names %s — update it on the SUDO sheet%s\n' "$YE" "${R_FILE[$r]}" "${R_LINE[$r]}" "$u" "$R"
	done
	term_close "$u renamed to $v" "$GR"
}

user_view() { # v
	us_sel_user || return
	local u=$SU
	term_open "Account — $u"
	page us_view_user "$u"
	term_close
}

us_view_user() { # user : everything worth knowing, for the pager
	local u=$1
	if us_win; then
		nt_net user "$u" 2>&1
		return
	fi
	printf '$ id %s\n' "$u"
	id "$u" 2>&1
	if command -v chage >/dev/null 2>&1 && { ((IS_ROOT)) || [[ -n $SUDO ]]; }; then
		printf '\n$ chage -l %s\n' "$u"
		as_root chage -l "$u" 2>&1
	fi
	if ((HAS_SUDO)) && { ((IS_ROOT)) || ((SUDO_SCAN)); }; then
		printf '\n$ sudo -l -U %s\n' "$u"
		as_root sudo -l -U "$u" 2>&1
	fi
	us_ak_path "$u" && {
		printf '\n$ ls -la %s\n' "${AKP%/*}"
		r_root "${AKP%/*}" ls -la "${AKP%/*}" 2>&1
	}
	if command -v last >/dev/null 2>&1; then
		printf '\n$ last %s | head -20\n' "$u"
		last "$u" 2>/dev/null | head -n 20
	fi
}

# --- Groups ---------------------------------------------------------------------
group_new() {
	us_can_change || return
	local name gid
	term_open "New group"
	ask name "  group name  "
	[[ -n $name ]] || {
		us_cancel
		return
	}
	us_name_ok "$name" || {
		us_cancel "\"$name\": $NW" "new group cancelled"
		return
	}
	us_gidx "$name" && {
		us_cancel "$name already exists." "$name exists"
		return
	}
	case $TOOLSET in
	shadow)
		ask gid "  gid         (empty = next free) "
		if [[ -n $gid ]]; then us_x groupadd -g "$gid" "$name"; else us_x groupadd "$name"; fi
		;;
	busybox) us_x addgroup "$name" ;;
	dscl) us_x dseditgroup -o create "$name" ;;
	net) us_x nt_net localgroup "$name" /add ;;
	esac
	if ((RC)); then term_close "could not create $name" "$RE"; else term_close "group $name created" "$GR"; fi
}

group_edit() { # e / Enter : members
	((SHEET == 1)) || return
	sel_gi || return
	us_can_change || return
	local i=$GI g=${G_NAME[$GI]} v w add="" del=""
	term_open "Members — $g"
	printf '  members: %s\n' "${G_MEM[$i]:-none}"
	[[ -n ${G_PRIM[$i]} ]] && printf '  primary group of: %s (not changed here)\n' "${G_PRIM[$i]}"
	ask v "  changes  (+user to add, -user to remove) "
	for w in $v; do
		case $w in
		-*) us_in "${w#-}" "${G_MEM[$i]}" && del+="${w#-} " || printf '  %s%s is not a member%s\n' "$YE" "${w#-}" "$R" ;;
		*)
			w=${w#+}
			us_uidx "$w" && add+="$w " || printf '  %sno account %s%s\n' "$YE" "$w" "$R"
			;;
		esac
	done
	[[ -n $add$del ]] || {
		us_cancel "unchanged."
		return
	}
	if [[ -n ${G_SUDO[$i]} ]]; then
		for w in $del; do
			us_guard "$w" revoke || {
				us_cancel "not removing $w: $GW" "refused: $GW"
				return
			}
		done
	fi
	for w in $add; do us_grp_add "$w" "$g"; done
	for w in $del; do us_grp_del "$w" "$g"; done
	term_close "$g updated" "$GR"
}

group_delete() {
	((SHEET == 1)) || return
	sel_gi || return
	local i=$GI g=${G_NAME[$GI]} a
	if [[ -n ${G_PRIM[$i]} ]]; then
		toast "$g is the primary group of ${G_PRIM[$i]} — refused" "$RE"
		return
	fi
	case $g in Administrators | Users | Guests | root | wheel | sudo | admin)
		toast "$g is a built-in group — refused" "$RE"
		return
		;;
	esac
	us_can_change || return
	term_open "Delete group — $g"
	printf '  members: %s\n' "${G_MEM[$i]:-none}"
	[[ -n ${G_SUDO[$i]} ]] && printf '  %sit grants sudo (%s)%s\n' "$YE" "${G_SUDO[$i]}" "$R"
	ask a "  Type the group name to delete it: "
	[[ $a == "$g" ]] || {
		us_cancel
		return
	}
	case $TOOLSET in
	shadow) us_x groupdel "$g" ;;
	busybox) us_x delgroup "$g" ;;
	dscl) us_x dseditgroup -o delete "$g" ;;
	net) us_x nt_net localgroup "$g" /delete ;;
	esac
	if ((RC)); then term_close "could not delete $g" "$RE"; else term_close "group $g deleted" "$GR"; fi
}

group_rename() {
	((SHEET == 1)) || return
	sel_gi || return
	local g=${G_NAME[$GI]} v r
	if [[ $TOOLSET != shadow ]]; then
		toast "renaming groups needs groupmod (not on this system)" "$YE"
		return
	fi
	us_can_change || return
	term_open "Rename group — $g"
	ask v "  new name  "
	[[ -n $v && $v != "$g" ]] || {
		us_cancel
		return
	}
	us_name_ok "$v" || {
		us_cancel "\"$v\": $NW" "rename cancelled"
		return
	}
	us_gidx "$v" && {
		us_cancel "$v already exists." "rename cancelled"
		return
	}
	us_x groupmod -n "$v" "$g" || {
		term_close "could not rename $g" "$RE"
		return
	}
	for ((r = 0; r < ${#R_KIND[@]}; r++)); do
		[[ " ${R_WHO[$r]//,/ } " == *" %$g "* ]] &&
			printf '  %s%s:%s still names %%%s — its members lose that rule until it is updated%s\n' "$YE" "${R_FILE[$r]}" "${R_LINE[$r]}" "$g" "$R"
	done
	term_close "$g renamed to $v" "$GR"
}

group_view() {
	((SHEET == 1)) || return
	sel_gi || return
	local g=${G_NAME[$GI]}
	term_open "Group — $g"
	if us_win; then
		page nt_net localgroup "$g"
	else
		page us_view_group "$g"
	fi
	term_close
}

us_view_group() {
	printf '$ getent group %s\n' "$1"
	getent group "$1" 2>&1 || grep "^$1:" /etc/group
}

# --- Keys -----------------------------------------------------------------------
key_add() { # [user] : i on KEYS, K on USERS
	local u=${1:-} key kres kfrom kexp line
	if [[ -z $u ]]; then
		u=$OP
		((SHEET == 2)) && sel_gi && u=${K_USER[$GI]}
	fi
	if [[ $u != "$ME" && $u != Administrators ]]; then us_can_change || return; fi
	term_open "Add SSH key"
	form_new
	form_add u account text "$u"
	form_add key "public key" text "" "paste the line, or a path to a .pub file"
	form_add kres restrict pick nothing "" "nothing|from addresses|no forwarding|both"
	form_add kfrom "from" text "" "comma list: 10.0.0.0/8,*.corp.example"
	form_add kexp "expires on" text "" "YYYY-MM-DD, empty = never (OpenSSH 8.2+)"
	form_run Continue key_add_check key_add_live || {
		term_close "no key added"
		return
	}
	us_key_told
	us_ak_path "$u"
	printf '  %sfile: %s%s\n' "$DI" "$AKP" "$R"
	line=$KLINE
	[[ -n $KOPTS ]] && line="$KOPTS $line"
	printf '\n  %s%s%s\n\n' "$TX" "$line" "$R"
	confirm_yes "  Add it to $u? [y/N] " || {
		us_cancel
		return
	}
	us_ak_add "$u" "$line"
	case $? in
	0) term_close "key added for $u" "$GR" ;;
	2) term_close "already there" "$YE" ;;
	*) term_close "could not write $AKP" "$RE" ;;
	esac
}

key_remove() {
	((SHEET == 2)) || return
	sel_gi || return
	local i=$GI n
	us_key_session "$i" && return
	[[ ${K_USER[$i]} == "$ME" ]] || us_win || us_can_change || return
	term_open "Remove key — ${K_CMT[$i]:-${K_FP[$i]}}"
	printf '  account: %s\n  key    : %s %s\n  file   : %s:%s\n\n' "${K_USER[$i]}" "${K_TYPE[$i]}" "${K_FP[$i]}" "${K_FILE[$i]}" "${K_LINE[$i]}"
	us_key_unknown_session "$i" || {
		us_cancel
		return
	}
	confirm_yes "  Remove it? (a backup of the file is kept) [y/N] " || {
		us_cancel
		return
	}
	us_key_line_ok "$i" || {
		term_close "nothing written — press r" "$YE"
		return
	}
	n=$((K_LINE[i] - 1))
	local -a keep=()
	local j
	for ((j = 0; j < ${#AKL[@]}; j++)); do ((j == n)) || keep+=("${AKL[$j]}"); done
	AKL=(${keep[@]+"${keep[@]}"})
	if us_ak_write "${K_USER[$i]}" "${K_FILE[$i]}"; then
		term_close "key removed" "$GR"
	else
		term_close "could not write ${K_FILE[$i]}" "$RE"
	fi
}

key_toggle() { # t : #~ marker on/off
	((SHEET == 2)) || return
	sel_gi || return
	local i=$GI n
	if ((! K_OFF[i])); then
		us_key_session "$i" && return
	fi
	[[ ${K_USER[$i]} == "$ME" ]] || us_win || us_can_change || return
	if ((K_OFF[i])); then term_open "Enable key"; else term_open "Disable key"; fi
	if ((! K_OFF[i])); then
		us_key_unknown_session "$i" || {
			us_cancel
			return
		}
	fi
	us_key_line_ok "$i" || {
		term_close "nothing written — press r" "$YE"
		return
	}
	n=$((K_LINE[i] - 1))
	if ((K_OFF[i])); then AKL[n]=${AKL[$n]#'#~ '}; else AKL[n]="#~ ${AKL[$n]}"; fi
	if us_ak_write "${K_USER[$i]}" "${K_FILE[$i]}"; then
		if ((K_OFF[i])); then term_close "key enabled" "$GR"; else term_close "key disabled (#~)" "$GR"; fi
	else
		term_close "could not write ${K_FILE[$i]}" "$RE"
	fi
}

key_options() { # e : the options in front of the key
	((SHEET == 2)) || return
	sel_gi || return
	local i=$GI n v pre=""
	[[ ${K_USER[$i]} == "$ME" ]] || us_win || us_can_change || return
	term_open "Key options — ${K_CMT[$i]:-${K_FP[$i]}}"
	printf '  %se.g. restrict · from="10.0.0.0/8" · expiry-time="20271231" · command="…"%s\n' "$DI" "$R"
	printf '  %san empty answer removes every option%s\n\n' "$DI" "$R"
	ask v "  options  " "${K_OPTS[$i]}"
	[[ $v == "${K_OPTS[$i]}" ]] && {
		us_cancel "unchanged."
		return
	}
	[[ $v == - ]] && v=""
	us_key_line_ok "$i" || {
		term_close "nothing written — press r" "$YE"
		return
	}
	n=$((K_LINE[i] - 1))
	((K_OFF[i])) && pre="#~ "
	AKL[n]="${pre}${v:+$v }${K_TYPE[$i]} ${K_B64[$i]}${K_CMT[$i]:+ ${K_CMT[$i]}}"
	if us_ak_write "${K_USER[$i]}" "${K_FILE[$i]}"; then
		term_close "options saved" "$GR"
	else
		term_close "could not write ${K_FILE[$i]}" "$RE"
	fi
}

key_view() {
	((SHEET == 2)) || return
	sel_gi || return
	term_open "Key — ${K_CMT[$GI]:-${K_FP[$GI]}}"
	page us_view_key "$GI"
	term_close
}

us_view_key() { # index
	local i=$1 tmp
	printf 'account : %s\nfile    : %s line %s\nstate   : %s\noptions : %s\n\n%s\n\n' "${K_USER[$i]}" "${K_FILE[$i]}" \
		"${K_LINE[$i]}" "$( ((K_OFF[i])) && echo 'off (#~)' || echo on)" "${K_OPTS[$i]:--}" "${K_RAW[$i]}"
	command -v ssh-keygen >/dev/null 2>&1 || return 0
	tmp=$(mktemp "${TMPDIR:-/tmp}/us-key.XXXXXX") || return 0
	printf '%s %s %s\n' "${K_TYPE[$i]}" "${K_B64[$i]}" "${K_CMT[$i]}" >"$tmp"
	ssh-keygen -l -f "$tmp" 2>&1
	ssh-keygen -l -E md5 -f "$tmp" 2>&1
	ssh-keygen -lv -f "$tmp" 2>&1 | sed '1d'
	rm -f -- "$tmp"
}

# --- Logins -----------------------------------------------------------------------
login_ban() { # i on LOGINS : the security tool bans the address, with its own question and guards
	local a=""
	((SHEET == 3)) && sel_gi && a=${L_FROM[$GI]}
	if [[ $a != *[.:]* ]]; then
		toast "this row has no address to ban" "$YE"
		return
	fi
	if [[ $OSTYPE != linux* || ! -r $TUI_ROOT/tools/security/tool.conf ]]; then
		toast "the security tool bans addresses, on Linux only; the firewall tool can block $a" "$YE"
		return
	fi
	term_open "Ban $a"
	run_tty bash "$TUI_ROOT/cli.sh" security ban "$a"
	term_close
}

login_view() { # v / Enter : the log lines behind the row
	((SHEET == 3)) || return
	sel_gi || return
	local i=$GI needle
	if [[ ${L_KIND[$i]} == fail ]]; then needle=${L_FROM[$i]}; else needle=${L_USER[$i]}; fi
	term_open "Log lines — $needle"
	page us_view_lines "$i" "$needle"
	term_close
}

us_view_lines() { # index needle
	local i=$1 n=$2
	if [[ ${L_KIND[$i]} == ok ]] && command -v last >/dev/null 2>&1; then
		printf '$ last %s\n' "$n"
		last "$n" 2>/dev/null
		printf '\n'
	fi
	case $AUTHSRC in
	"") printf 'no auth log on this host\n' ;;
	unified)
		printf '$ log show --last 1d --predicate %s | grep %s\n' "'$US_MAC_PRED'" "$n"
		as_root log show --last 1d --style syslog --predicate "$US_MAC_PRED" 2>/dev/null | grep -F -- "$n"
		;;
	journal)
		printf '$ journalctl _COMM=sshd | grep %s\n' "$n"
		if ((SUDO_SCAN || IS_ROOT)); then as_root journalctl -q --no-pager _COMM=sshd 2>/dev/null; else journalctl -q --no-pager _COMM=sshd 2>/dev/null; fi | grep -F -- "$n"
		;;
	*)
		printf '$ grep %s %s\n' "$n" "$AUTHSRC"
		r_root "$AUTHSRC" cat -- "$AUTHSRC" 2>/dev/null | grep -F -- "$n"
		;;
	esac
}

log_follow() { # L : the whole auth log, opened at its newest lines; f follows live
	if [[ -z $AUTHSRC ]]; then
		toast "no auth log found on this host" "$YE"
		return
	fi
	if [[ $AUTHSRC == unified ]]; then
		toast "macOS keeps sshd in the unified log: S reads its last day into LOGINS" "$YE"
		return
	fi
	term_open "Auth log — $AUTHSRC"
	if [[ $AUTHSRC == journal ]]; then
		PB_FOLLOW=(as_root journalctl --no-pager -n 50 -f _COMM=sshd)
		page_journal as_root journalctl --no-pager -q -o short-iso _COMM=sshd
	else
		PB_FOLLOW=(r_root "$AUTHSRC" tail -n 50 -f "$AUTHSRC")
		page_file "$AUTHSRC" end
	fi
	term_close
}

# --- Sudo rules -------------------------------------------------------------------
sudo_new_norm() { # cmds -> one space after each comma ; 1 + SW, the word without a full path
	local c w out="" IFS=,
	[[ $cmds == ALL ]] && return 0
	set -f
	for c in $cmds; do
		c=${c#"${c%%[![:space:]]*}"}
		c=${c%"${c##*[![:space:]]}"}
		w=${c%% *}
		if [[ $w != /* ]]; then
			SW=$w
			set +f
			return 1
		fi
		out+="${out:+, }$c"
	done
	set +f
	cmds=$out
	[[ -n $cmds ]]
}

sudo_new_live() { # form hook: the rule as it will be written
	FORM_NOTES=("$who ALL=($runas) $cmds")
	[[ $np == y ]] && FORM_NOTES=("$who ALL=($runas) NOPASSWD: $cmds")
	return 0
}

sudo_new_check() {
	SW=""
	if [[ $who == %* ]]; then
		us_gidx "${who#%}" || {
			form_bad who "no group ${who#%}"
			return 1
		}
	else
		us_uidx "$who" || {
			form_bad who "no account ${who:-given}"
			return 1
		}
	fi
	sudo_new_norm || {
		form_bad cmds "\"$SW\" is not an absolute path — sudo needs full paths"
		return 1
	}
	[[ -n $runas ]] || {
		form_bad runas "ALL:ALL, or an account"
		return 1
	}
	case ${name:-cli-toolbox-${who#%}} in */* | *.* | *~)
		form_bad name "sudo ignores drop-in names with a dot or ending in ~"
		return 1
		;;
	esac
	return 0
}

sudo_new() {
	if us_win; then
		toast "Windows: give admin rights with A on the USERS sheet" "$YE"
		return
	fi
	us_can_change || return
	local who cmds runas np name rule SW
	term_open "New sudo rule"
	form_new
	form_add who for text "" "an account, or %group"
	form_add cmds commands text ALL "ALL, or absolute paths separated by commas"
	form_add runas "run as" text ALL:ALL
	form_add np "no password" yn n "NOPASSWD: sudo does not ask"
	form_add name "file name" text "" "in /etc/sudoers.d; empty = cli-toolbox-<for>"
	form_run "Check and install" sudo_new_check sudo_new_live || {
		term_close "new rule cancelled"
		return
	}
	name=${name:-cli-toolbox-${who#%}}
	if [[ $np == y ]]; then np="NOPASSWD: "; else np=""; fi
	rule="$who ALL=($runas) $np$cmds"
	us_sudo_install "$name" "$rule" || {
		term_close "rule not installed" "$RE"
		return
	}
	term_close "sudo rule installed: $name" "$GR"
}

sudo_edit() { # e : visudo on the file (it checks before saving)
	((SHEET == 4)) || return
	sel_gi || return
	local f=${R_FILE[$GI]}
	if us_win; then
		toast "Windows: manage admins with A on the USERS sheet" "$YE"
		return
	fi
	us_can_change || return
	((HAS_VISUDO)) || {
		toast "visudo not found — not editing sudoers without its check" "$RE"
		return
	}
	term_open "visudo — $f"
	if [[ $f == /etc/sudoers ]]; then us_x visudo; else us_x visudo -f "$f"; fi
	term_close "$f — visudo finished"
}

sudo_remove() { # d : a drop-in file
	((SHEET == 4)) || return
	sel_gi || return
	local f=${R_FILE[$GI]} r u
	if [[ $f != /etc/sudoers.d/* ]]; then
		toast "only files in /etc/sudoers.d are removed here — e edits this one" "$YE"
		return
	fi
	# Would it take the operator's (or the last admin's) sudo away?
	for ((r = 0; r < ${#R_KIND[@]}; r++)); do
		[[ ${R_FILE[$r]} == "$f" && ${R_KIND[$r]} == rule ]] || continue
		for u in "$OP" "${U_NAME[@]}"; do
			us_uidx "$u" || continue
			((U_ADMIN[UI])) || [[ $u == "$OP" ]] || continue
			us_rule_grants "$r" "$u" || continue
			us_sudo_without_file "$u" "$f" && continue
			us_in "$ADMIN_GRP" "${U_GROUPS[$UI]}" && continue
			if [[ $u == "$OP" ]]; then
				toast "this file is how you get sudo — refused" "$RE"
				return
			fi
			us_admins_but "$u"
			if ((NADM == 0)); then
				toast "it grants the last admin ($u) — refused" "$RE"
				return
			fi
		done
	done
	us_can_change || return
	term_open "Remove sudo file — $f"
	r_root "$f" cat -- "$f" 2>/dev/null | sed 's/^/    /'
	printf '\n'
	confirm_yes "  Remove $f? [y/N] " || {
		us_cancel
		return
	}
	us_x rm -f -- "$f" || {
		term_close "could not remove $f" "$RE"
		return
	}
	((HAS_VISUDO)) && us_x visudo -c
	term_close "${f##*/} removed" "$GR"
}

sudo_check() { # T
	if us_win; then
		toast "no sudoers on Windows" "$YE"
		return
	fi
	((HAS_VISUDO)) || {
		toast "visudo not found" "$YE"
		return
	}
	us_can_change || return
	term_open "Check sudoers"
	us_x visudo -c
	if ((RC)); then term_close "sudoers has errors — see above" "$RE"; else term_close "sudoers ok" "$GR"; fi
}

sudo_view() {
	((SHEET == 4)) || return
	sel_gi || return
	local f=${R_FILE[$GI]}
	if us_win; then
		term_open "Administrators"
		page nt_net localgroup Administrators
		term_close
		return
	fi
	term_open "Sudoers — $f"
	page r_root "$f" cat -- "$f"
	term_close
}

# --- Scan as root, system accounts ------------------------------------------------
do_rootscan() { # S
	action_busy && return
	if us_win; then
		toast "Windows: start Git Bash as administrator to read and change everything" "$YE"
		return
	fi
	if ((IS_ROOT)); then
		toast "already running as root" "$YE"
		return
	fi
	if [[ -z $SUDO ]]; then
		toast "no sudo on this system" "$YE"
		return
	fi
	term_open "Read as root"
	printf '  %sshadow, sudoers, other accounts'"'"' keys and the auth log need root.%s\n\n' "$DI" "$R"
	if run_read sudo -v; then
		SUDO_SCAN=1
		term_close "reading as root" "$GR"
	else
		term_close "sudo failed" "$RE"
	fi
}

do_system() { # p
	if ((SHOW_SYS)); then SHOW_SYS=0; else SHOW_SYS=1; fi
	build_list
	if ((SHOW_SYS)); then toast "system accounts shown" "$GR"; else toast "system accounts hidden"; fi
}

# --- Key dispatch -------------------------------------------------------------------
activate() { # Enter / o / second click
	if [[ $ST != ok ]]; then
		start_scan
		return
	fi
	action_busy && return
	if ! sel_gi; then
		case $SHEET in
		0) user_new ;;
		1) group_new ;;
		2) key_add ;;
		4) sudo_new ;;
		*) start_scan "refreshed" ;;
		esac
		return
	fi
	case $SHEET in
	0) user_edit ;;
	1) group_edit ;;
	2) key_view ;;
	3) login_view ;;
	4) sudo_view ;;
	esac
}

do_key() { # key -> the sheet's action
	us_pre || return
	case "$1:$SHEET" in
	i:0) user_new ;;
	i:1) group_new ;;
	i:2) key_add ;;
	i:4) sudo_new ;;
	i:3) login_ban ;;
	e:0) user_edit ;;
	e:1) group_edit ;;
	e:2) key_options ;;
	e:4) sudo_edit ;;
	d:0) user_delete ;;
	d:1) group_delete ;;
	d:2) key_remove ;;
	d:4) sudo_remove ;;
	t:0) user_lock ;;
	t:2) key_toggle ;;
	n:0) user_rename ;;
	n:1) group_rename ;;
	v:0) user_view ;;
	v:1) group_view ;;
	v:2) key_view ;;
	v:3) login_view ;;
	v:4) sudo_view ;;
	A:0) user_sudo ;;
	K:0) us_sel_user && key_add "$SU" ;;
	P:0) user_password ;;
	W:0) user_force ;;
	E:0) user_expiry ;;
	*) not_here "$1" "not on this sheet (? lists the keys)" ;;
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
	KEY:[iedtnvAKPWE]) do_key "${EV#KEY:}" ;;
	KEY:T) us_pre && sudo_check ;;
	KEY:L) us_pre && log_follow ;;
	KEY:S) do_rootscan ;;
	KEY:p) do_system ;;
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
us_cut() { # var text width : text cut to width with a trailing ~
	local _t=$2
	((${#_t} > $3)) && _t="${_t:0:$(($3 - 1))}~"
	printf -v "$1" '%s' "$_t"
}

cli_verb() { # lock|unlock user : (act_cli, lib/tui.sh)
	local v=$1 n=$2 i gi=-1 st
	us_os
	scan_apply <<EOF
$(scan_job)
EOF
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do [[ $n == "${U_NAME[$i]}" ]] && gi=$i && break; done
	SHEET=0 SHOW_SYS=1
	build_list
	us_pre || return
	if ((gi < 0)) || ! cli_sel "$gi"; then
		cli_bad "no account named \"$n\" (see --list)"
		return
	fi
	st=${U_STATE[$gi]}
	if [[ $UOS == linux ]] && ((! SHADOW_OK)); then
		cli_bad "whether $n is locked can only be read as root"
	elif [[ $st == locked || $st == expired || $st == disabled ]] && [[ $v == unlock ]]; then
		user_lock
	elif [[ $st == expired || $st == disabled ]]; then
		cli_same "$n is already $st"
	elif [[ $st == locked && $TOOLSET == busybox && ${U_KEYS[$gi]} == "${U_OFF[$gi]}" ]]; then
		cli_same "$n is already locked"
	elif [[ $v == unlock ]]; then
		cli_same "$n is not locked"
	else
		us_guard "$n" lock || {
			cli_bad "$n: $GW"
			return
		}
		# A locked password alone still lets SSH keys in: finish the job.
		[[ $st == locked ]] && U_STATE[gi]=ok
		cli_ok "Lock $n?" && user_lock
	fi
}

tool_check() { # --check [NAME...] : lib/check.sh holds the contract
	local i n
	if [[ -z ${_CHECK_LIB_LOADED:-} ]]; then
		printf 'users: --check needs lib/check.sh from the toolbox\n' >&2
		return 3
	fi
	ck_begin users "$@" || return "$CK_RC"
	scan_apply <<EOF
$(scan_job)
EOF
	if [[ $ST != ok ]]; then
		ck_add unknown - "${ST_ERR:-could not read the accounts}"
		ck_end
		return
	fi
	[[ $UOS == linux ]] && ((! SHADOW_OK)) && ck_add unknown - "password states can only be read as root"
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		n=${U_NAME[$i]}
		case ${U_STATE[$i]} in
		"empty pw") ck_add crit "$n" "has an empty password" ;;
		expired | "pw expired")
			if [[ -n ${U_SUDO[$i]} && ${U_SUDO[$i]} != - ]]; then
				ck_add warn "$n" "an administrator, ${U_STATE[$i]/pw/password}"
			else
				ck_add ok "$n" "${U_STATE[$i]}"
			fi
			;;
		*) ck_add ok "$n" "${U_STATE[$i]}" ;;
		esac
	done
	ck_end
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i
	if [[ -z ${_UT_LIB_LOADED:-} ]]; then
		printf 'users: --json needs lib/util.sh from the toolbox\n' >&2
		return 1
	fi
	scan_apply <<EOF
$(scan_job)
EOF
	js_open users
	js_val state "$ST" error "$ST_ERR" system "$UOS" sudoers_read? "$((SUDOERS_OK ? 1 : 0))" shadow_read? "$((SHADOW_OK ? 1 : 0))"
	if [[ $ST != ok ]]; then
		js_close
		return 1
	fi
	js_table users
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		js_row name "${U_NAME[$i]}" uid "${U_UID[$i]#-}" state "${U_STATE[$i]}" person? "$((U_HUMAN[i] ? 1 : 0))" \
			keys# "${U_KEYS[$i]}" sudo "${U_SUDO[$i]}" groups "${U_GROUPS[$i]}"
	done
	js_table groups
	for ((i = 0; i < ${#G_NAME[@]}; i++)); do
		js_row name "${G_NAME[$i]}" gid "${G_GID[$i]#-}" members "${G_MEM[$i]}" sudo "${G_SUDO[$i]}"
	done
	js_table keys
	for ((i = 0; i < ${#K_USER[@]}; i++)); do
		js_row user "${K_USER[$i]}" type "${K_TYPE[$i]}" bits# "${K_BITS[$i]}" on? "$((K_OFF[i] ? 0 : 1))" \
			fingerprint "${K_FP[$i]}" comment "${K_CMT[$i]}"
	done
	js_table sudo_rules
	for ((i = 0; i < ${#R_KIND[@]}; i++)); do
		[[ ${R_KIND[$i]} == rule || ${R_KIND[$i]} == admin ]] || continue
		js_row file "${R_FILE[$i]}" line# "${R_LINE[$i]}" text "${R_TEXT[$i]}"
	done
	js_table failed_logins
	for ((i = 0; i < ${#L_KIND[@]}; i++)); do
		[[ ${L_KIND[$i]} == fail ]] || continue
		js_row from "${L_FROM[$i]}" count# "${L_N[$i]}" users "${L_USER[$i]}"
	done
	js_close
}

print_plain() {
	local i n st aux nm k
	# A lone copy of this folder has no lib/: the stand-ins near the top
	# keep the scan running with less detail; say so once.
	[[ -n ${_SK_LIB_LOADED:-} && -n ${_DT_LIB_LOADED:-} && -n ${_NT_LIB_LOADED:-} ]] ||
		printf 'users: lib/ not found (lone folder): no key fingerprints or sizes, expiry as raw epoch days.\n' >&2
	scan_apply <<EOF
$(scan_job)
EOF
	printf '\n  %s %s\n' "USERS MANAGER" "$TOOLBOX_VERSION"
	if [[ $ST != ok ]]; then
		printf '  %s\n\n' "${ST_ERR:-could not read the accounts}"
		return 1
	fi
	st="read-only"
	((IS_ROOT)) && st=root
	[[ $UOS == windows ]] && { if ((ADMIN)); then st=admin; else st="not elevated"; fi; }
	if [[ $UOS == windows ]]; then
		printf '  windows · net · %s\n' "$st"
	else
		printf '  %s · %s · %s · shadow %s · sudoers %s · auth log %s\n' "$UOS" "$TOOLSET" "$st" \
			"$( ((SHADOW_OK)) && echo read || echo 'needs root')" "$( ((SUDOERS_OK)) && echo read || echo 'needs root')" \
			"${AUTHSRC:-none}"
	fi

	n=0
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do ((U_HUMAN[i])) && n=$((n + 1)); done
	printf '\n  USERS (%s, %s system accounts hidden)\n' "$n" "$((${#U_NAME[@]} - n))"
	printf '  %-20s %-10s %-6s %-5s %-24s %s\n' NAME STATE UID KEYS SUDO GROUPS
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		((U_HUMAN[i])) || continue
		us_cut nm "${U_NAME[$i]}" 20
		us_cut aux "${U_SUDO[$i]:--}" 24
		printf '  %-20s %-10s %-6s %-5s %-24s %s\n' "$nm" "${U_STATE[$i]}" "${U_UID[$i]}" "${U_KEYS[$i]}" "$aux" "${U_GROUPS[$i]:--}"
	done

	printf '\n  GROUPS WITH MEMBERS\n'
	printf '  %-20s %-7s %s\n' NAME GID MEMBERS
	for ((i = 0; i < ${#G_NAME[@]}; i++)); do
		[[ -n ${G_MEM[$i]} ]] || continue
		us_cut nm "${G_NAME[$i]}" 20
		printf '  %-20s %-7s %s%s\n' "$nm" "${G_GID[$i]}" "${G_MEM[$i]}" "${G_SUDO[$i]:+  [sudo]}"
	done

	printf '\n  SSH KEYS (%s)\n' "${#K_USER[@]}"
	printf '  %-14s %-11s %-4s %-50s %s\n' USER TYPE ON SHA256 COMMENT
	for ((i = 0; i < ${#K_USER[@]}; i++)); do
		sk_kshort "${K_TYPE[$i]}" "${K_BITS[$i]}"
		k=yes
		((K_OFF[i])) && k=no
		us_cut nm "${K_USER[$i]}" 14
		printf '  %-14s %-11s %-4s %-50s %s\n' "$nm" "$KS" "$k" "${K_FP[$i]#SHA256:}" "${K_CMT[$i]}"
	done

	if ((${#R_KIND[@]})); then
		printf '\n  SUDO RULES (%s)\n' "${#R_KIND[@]}"
		for ((i = 0; i < ${#R_KIND[@]}; i++)); do
			[[ ${R_KIND[$i]} == rule || ${R_KIND[$i]} == admin ]] || continue
			printf '  %-28s %s\n' "${R_FILE[$i]##*/}:${R_LINE[$i]}" "${R_TEXT[$i]}"
		done
	fi

	n=0
	for ((i = 0; i < ${#L_KIND[@]}; i++)); do [[ ${L_KIND[$i]} == fail ]] && n=$((n + 1)); done
	if ((n)); then
		printf '\n  FAILED LOGINS BY SOURCE (top 10 of %s)\n' "$n"
		printf '  %-40s %-6s %s\n' FROM COUNT USERS
		n=0
		for ((i = 0; i < ${#L_KIND[@]} && n < 10; i++)); do
			[[ ${L_KIND[$i]} == fail ]] || continue
			us_cut aux "${L_USER[$i]}" 40
			printf '  %-40s %-6s %s\n' "${L_FROM[$i]}" "${L_N[$i]}" "$aux"
			n=$((n + 1))
		done
	fi
	((SHADOW_OK || IS_ROOT)) || [[ $UOS != linux ]] ||
		printf '\n  Password states, sudo rules and other accounts'"'"' keys need root: run it with sudo.\n'
	printf '\n  %s\n\n' "Run ./cli.sh users in a terminal for the interactive UI."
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
	if declare -F cli_help >/dev/null; then cli_help; fi
}

# --- Main -------------------------------------------------------------------
main() {
	if [[ -z ${_TUI_LIB_LOADED:-} ]]; then
		printf 'users: missing shared UI library: %s\n' "$TUI_LIB" >&2
		printf 'users: the TUI needs the toolbox root (lib/tui.sh two levels up).\n' >&2
		printf 'users: ./cli.sh users --list still works without it.\n' >&2
		exit 1
	fi
	TUI_TITLE="USERS MANAGER"
	TUI_DWG="USR-018"
	shopt -s checkwinsize 2>/dev/null
	load_settings
	detect_colors
	make_blanks
	detect_os
	pick_sudo
	us_os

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
			act_cli users "$@"
			exit $?
		fi
		printf 'users: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
