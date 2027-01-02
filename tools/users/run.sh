#!/usr/bin/env bash
# ============================================================================
#  USERS MANAGER  (part of CLI TOOLBOX; shows the toolbox release version)
#  Accounts, groups, sudo rights, SSH keys and logins, with lockout guards.
#  Sheets 01 users 02 groups 03 keys 04 logins 05 sudo 06 sessions 07 review
#  Keys   ↑↓ / j k  move     ←→ / Tab / h l  switch sheet     1–7  a sheet
#         Enter  edit (users) · members (groups) · go to it (review) · view
#         i new (user / group / key / sudo rule)  e edit  d delete  n rename
#         t lock/unlock a user · key on/off   A sudo (admin) grant/revoke
#         K add an SSH key · end a session (sessions)  m message  P password
#         W must change  E expiry  c clear failed logins  X offboard  M homes
#         I import accounts  V password policy  H sudo use  w whose address
#         v view · report  T check sudoers  L auth log  S rescan as root
#         p system accounts  r refresh  / find  ? help  s settings  q quit
#  Guards root, yourself, the last admin, your session and its key: refused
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
PK_LIB="${SCRIPT_DIR}/../../lib/procs.sh"
# shellcheck source=../../lib/procs.sh
[[ -r $PK_LIB ]] && . "$PK_LIB"
WF_LIB="${SCRIPT_DIR}/../../lib/files.sh"
# shellcheck source=../../lib/files.sh
[[ -r $WF_LIB ]] && . "$WF_LIB"
US_BACKUPS="${SCRIPT_DIR}/backups" # lib/files.sh: policy files; a folder per key folder of root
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
SHEETS=7 # 0 users  1 groups  2 keys  3 logins  4 sudo  5 sessions  6 review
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
TUI_NAME="Users Manager"
SUBTITLE="accounts, groups, sudo, keys, logins"
SHEET_FULL=(USERS GROUPS KEYS LOGINS SUDO SESSIONS REVIEW)
SHEET_ABBR=(USR GRP KEY LOG SUD NOW REV)
SHEET_COUNTED=(1 1 1 1 1 1 1)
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
CNT=(0 0 0 0 0 0 0)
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
# Sessions: who is logged in now (S_MINE: 1 this tool runs in it, 2 it may)
S_USER=() S_TTY=() S_FROM=() S_WHEN=() S_IDLE=() S_ID=() S_MINE=() S_NP=() S_WHAT=()
US_VIA=""  # accounts this tool was started through (su, sudo)
# Per account: directory source, last login day, failed tries, second factor, sessions now
U_DIR=() U_LL=() U_FC=() U_FL=() U_2FA=() U_NOW=()
LL_SINCE="" # the day the login records begin
FL_DENY="" FL_UNL="" FL_TOOL="" # lockout: after how many tries, for how long, kept by faillock / pam_tally2
Q_SVC=() Q_MOD=() Q_OPT=()      # PAM lines that ask for a second factor
G_DIR=" "                       # groups of a directory
# Account review (us_review)
V_KIND=() V_WHO=() V_CODE=() V_TEXT=() V_UI=()
# Home folders, measured with M (kept across rescans)
HM_N=() HM_KB=() HM_T=() HM_PART=() HM_ARG=()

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
#   D|u or g|name|source                   kept by a directory (LDAP, AD …), not in the local files
#   Y|user|tty|from|when|idle|id|mine|processes|what   session (mine: 1 this tool runs in it, 2 it may)
#   B|user user                            accounts this tool was started through
#   M|user|day                             last login in days since 1970, 0 = never ; no user: records since
#   F|user|count|latest|source|minutes     failed tries that count for a lockout ; minutes left, -1 = until reset
#   F|-|limit|seconds|program              the lockout rule
#   Q|service|module|options               PAM line that asks for a second factor
#   T|user|yes or no                       ~/.google_authenticator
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
	local passwd_txt group_txt shadow_txt="" lpw="" lgr="" DIRSRC=""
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
		us_dir_find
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
			[Aa]llow[Uu]sers | [Aa]llow[Gg]roups | [Dd]eny[Uu]sers | [Dd]eny[Gg]roups | [Aa]uthorized[Kk]eys[Ff]ile | \
			[Aa]uthentication[Mm]ethods)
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
		if [[ -n $lpw && $lpw != *" $nm "* ]]; then
			sp=dir
			printf 'D|u|%s|%s\n' "$nm" "${DIRSRC:-nss}"
		elif ((sok)); then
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
		[[ -n $lgr && $lgr != *" $gn "* ]] && printf 'D|g|%s|%s\n' "$gn" "${DIRSRC:-nss}"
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
	us_sessions "$passwd_txt"
	[[ $os == linux ]] || return 0
	us_last_days
	local pam="" homes=()
	for f in /etc/pam.d/*; do [[ -f $f && -r $f ]] && pam+="@@${f##*/}"$'\n'$(<"$f")$'\n'; done
	pam=$(us_pam <<<"$pam")
	while IFS= read -r line; do [[ $line == Q* ]] && printf '%s\n' "$line"; done <<<"$pam"
	us_lockouts "$pam"
	while IFS=: read -r nm _ uid _ _ home _; do
		[[ $uid =~ ^[0-9]+$ && $home == /?* ]] && ((uid == 0 || (uid >= umin && uid != 65534))) && homes+=("$nm" "$home")
	done <<<"$passwd_txt"
	us_second ${homes[@]+"${homes[@]}"}
	return 0
}

us_dir_find() { # which accounts are not local (LDAP, AD, SSSD) -> lpw lgr DIRSRC ; adds to passwd_txt those seen logging in
	local l w n
	[[ -r /etc/passwd && -r /etc/group ]] && command -v getent >/dev/null 2>&1 || return 0
	lpw=" " lgr=" "
	while IFS=: read -r n _; do [[ -n $n ]] && lpw+="$n "; done </etc/passwd
	while IFS=: read -r n _; do [[ -n $n ]] && lgr+="$n "; done </etc/group
	[[ -r /etc/nsswitch.conf ]] || return 0
	while read -r l w; do
		[[ $l == passwd: ]] || continue
		while [[ $w == *\[*\]* ]]; do w="${w%%\[*}${w#*\]}"; done
		for l in ${w%%#*}; do
			case $l in files | compat | systemd | db) ;; *) DIRSRC+="${DIRSRC:+, }$l" ;; esac
		done
	done </etc/nsswitch.conf
	[[ -n $DIRSRC ]] || return 0
	# A directory is seldom listed whole: add the accounts that were here.
	for n in $({
		who
		last -w -n 300
	} 2>/dev/null | awk '!($1 in s) { s[$1] = 1; print $1 }' | head -n 60); do
		[[ $n =~ ^[A-Za-z0-9._@\\-]+$ && $'\n'$passwd_txt != *$'\n'"$n:"* ]] || continue
		w=$(getent passwd "$n" 2>/dev/null)
		[[ $w == *:*:*:* ]] && passwd_txt+=$'\n'"$w"
	done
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

# --- Sessions: who is logged in, and which of them this tool runs in ----------
us_procs() { # -> PR_P PR_PP PR_T PR_C : pid, parent, terminal and name of every process
	local f s c t maj min set=0
	PR_P=() PR_PP=() PR_T=() PR_C=()
	if [[ -r /proc/self/stat ]]; then
		[[ $- == *f* ]] && set=1
		for f in /proc/[0-9]*/stat; do
			s=""
			{ IFS= read -r -d '' s; } 2>/dev/null <"$f"
			[[ $s == *") "* ]] || continue
			c=${s#*\(}
			s=${s##*) } # the name may hold spaces, brackets and line ends
			c=${c%") $s"}
			c=${c//[[:cntrl:]]/?}
			f=${f#/proc/}
			set -f
			# shellcheck disable=SC2086
			set -- $s
			((set)) || set +f
			t=$5 maj=$((($5 >> 8) & 4095)) min=$((($5 & 255) | (($5 >> 12) & 1048320)))
			case $maj in
			13[6-9] | 14[0-3]) t=pts/$(((maj - 136) * 256 + min)) ;;
			4) if ((min < 64)); then t=tty$min; else t=ttyS$((min - 64)); fi ;;
			0) t="" ;;
			*) t="?" ;;
			esac
			PR_P+=("${f%/stat}") PR_PP+=("$2") PR_T+=("$t") PR_C+=("${c//|/!}")
		done
	else
		while read -r f s t c; do
			[[ $f =~ ^[0-9]+$ ]] || continue
			[[ $t == *'?'* ]] && t=""
			c=${c##*/}
			PR_P+=("$f") PR_PP+=("$s") PR_T+=("$t") PR_C+=("${c//|/!}")
		done < <(LC_ALL=C ps -A -o pid= -o ppid= -o tty= -o comm= 2>/dev/null)
	fi
}

# What this tool hangs on: its parents, their terminals, logind sessions and
# accounts. Behind tmux or screen the parents end at the server, so every
# attached client of such a program counts too, and behind a login from this
# very machine every terminal that runs ssh: ending any of these, or what they
# were started from, could end us.
us_mine() { # "passwd text" -> MY_PID MY_TTY MY_ID MY_VIA (accounts) MY_ALL (accounts: every session)
	local i mux=" " loop=0 a c
	MY_PID=" " MY_TTY=" " MY_ID=" " MY_VIA=" " MY_ALL=" "
	local -a at=()
	for ((i = 0; i < ${#PR_P[@]}; i++)); do at[PR_P[i]]=$i; done
	us_mine_up $$ "$1"
	if declare -F nt_ssh_session >/dev/null; then
		nt_ssh_session
		case ${NT_SSH_FROM#::ffff:} in
		"") ((${NT_SX:-0})) && loop=1 ;; # a login over ssh, and nothing tells from where
		127.* | ::1) loop=1 ;;
		"${NT_SSH_LADDR#::ffff:}") loop=1 ;;
		*)
			c=$(nt_addrs)
			[[ -n $c ]] || loop=1 # no ip or ifconfig: it may well be this machine
			for a in $c; do [[ $a == "${NT_SSH_FROM#::ffff:}" ]] && loop=1; done
			;;
		esac
	fi
	for a in 1 2 3; do # one inside another: a client can lead to the next server
		for ((i = 0; i < ${#PR_P[@]}; i++)); do
			[[ -n ${PR_T[i]} ]] || continue
			c=${PR_C[i]%%:*}
			if [[ $mux == *" $c "* ]] || { ((loop)) && [[ $c == ssh || $c == mosh-client ]]; }; then us_mine_up "${PR_P[i]}" "$1"; fi
		done
	done
	return 0
}

us_mine_up() { # pid "passwd text" : that process and its parents (us_mine: at, mux, MY_*)
	local p=$1 n=0 i k l x c
	while ((p > 1 && n++ < 64)); do
		[[ -n ${at[p]:-} && $MY_PID != *" $p "* ]] || break
		i=${at[p]}
		MY_PID+="$p "
		[[ -n ${PR_T[i]} && ${PR_T[i]} != "?" ]] && MY_TTY+="${PR_T[i]} "
		c=${PR_C[i]%%:*}
		case $c in tmux | screen | SCREEN | dtach | abduco | zellij) [[ $mux == *" $c "* ]] || mux+="$c " ;; esac
		x=""
		if [[ -r /proc/$p/status ]]; then
			while read -r k l _; do [[ $k == Uid: ]] && x=$l && break; done 2>/dev/null <"/proc/$p/status"
			l=""
			{ read -r l; } 2>/dev/null <"/proc/$p/sessionid"
			[[ $l =~ ^[0-9]+$ && $l != 4294967295 ]] && MY_ID+="$l "
			while IFS= read -r l; do
				[[ $l =~ /session-([A-Za-z0-9]+)\.scope ]] && MY_ID+="${BASH_REMATCH[1]} "
				[[ $l =~ /user@([0-9]+)\.service ]] && us_name_of "${BASH_REMATCH[1]}" "$2" && MY_ALL+="$NM "
			done 2>/dev/null <"/proc/$p/cgroup"
		elif [[ ! -d /proc/self ]]; then
			x=$(ps -o uid= -p "$p" 2>/dev/null)
			x=${x//[!0-9]/}
		fi
		[[ -n $x && $x != 0 ]] && us_name_of "$x" "$2" && [[ $MY_VIA != *" $NM "* ]] && MY_VIA+="$NM "
		p=${PR_PP[i]}
	done
	return 0
}

us_name_of() { # uid "passwd text" -> NM ; 1 when unknown
	local l n u
	NM=""
	while IFS=: read -r n _ u _; do [[ $u == "$1" ]] && NM=$n && return 0; done <<<"$2"
	[[ -z $DIRSRC ]] || IFS=: read -r NM _ < <(getent passwd "$1" 2>/dev/null)
	[[ -n $NM ]]
}

us_ses_add() { # user tty from when idle id : one row per terminal (NS_*)
	local i
	for ((i = 0; i < ${#NS_U[@]}; i++)); do
		[[ -n $2 && ${NS_T[i]} == "$2" ]] || continue
		[[ -n ${NS_F[i]} ]] || NS_F[i]=$3
		[[ -n ${NS_W[i]} ]] || NS_W[i]=$4
		NS_D[i]=$6
		return 0
	done
	NS_U+=("$1") NS_T+=("$2") NS_F+=("$3") NS_W+=("$4") NS_I+=("$5") NS_D+=("$6")
}

us_who() { # LC_ALL=C who -u on stdin -> rows
	local l u t a b c rest from idle mon='^(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)$'
	while IFS= read -r l; do
		read -r u t a b c rest <<<"$l"
		from="" idle=""
		if [[ $a =~ $mon ]]; then # coreutils, macOS: name line Mon DD HH:MM idle pid (host)
			read -r idle _ <<<"$rest"
			[[ $rest =~ \(([^()]*)\)[[:space:]]*$ ]] && from=${BASH_REMATCH[1]}
			a="$a $b $c"
		elif [[ $a =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
			idle=$c
			[[ $rest =~ \(([^()]*)\)[[:space:]]*$ ]] && from=${BASH_REMATCH[1]}
			a="$a $b"
		elif [[ $b =~ $mon ]]; then # busybox: name line idle Mon DD HH:MM:SS host
			idle=$a
			read -r a from <<<"$rest"
			a="$b $c ${a%:*}"
		else continue; fi
		[[ $t == seat* ]] && continue # the login screen, beside the session itself
		case $idle in .) idle=active ;; old) idle=">1 day" ;; "?") idle="" ;; esac
		us_ses_add "$u" "$t" "$from" "$a" "$idle" ""
	done
}

us_logind() { # loginctl show-session blocks on stdin -> rows
	local l id="" nm="" tty="" rh="" cls="" st="" ts="" sv=""
	while IFS= read -r l || [[ -n $id ]]; do
		case $l in
		"")
			if [[ -n $id && -n $nm && $st != closing && $cls != *greeter* && $cls != manager* && $cls != background* ]]; then
				us_ses_add "$nm" "$tty" "$rh" "$ts" "" "$id"
			fi
			id="" nm="" tty="" rh="" cls="" st="" ts="" sv=""
			;;
		Id=*) id=${l#*=} ;;
		Name=*) nm=${l#*=} ;;
		TTY=*) tty=${l#*=} tty=${tty#/dev/} ;;
		RemoteHost=*) rh=${l#*=} ;;
		Class=*) cls=${l#*=} ;;
		State=*) st=${l#*=} ;;
		Timestamp=*)
			read -r _ ts sv _ <<<"${l#*=}"
			ts="$ts ${sv%:*}"
			;;
		esac
	done
}

us_sessions() { # "passwd text" -> Y lines, B (accounts this tool came in through)
	local i j k ids="" l c mine np cmd any=0 u t
	NS_U=() NS_T=() NS_F=() NS_W=() NS_I=() NS_D=()
	us_procs
	us_mine "$1"
	us_who < <(LC_ALL=C who -u 2>/dev/null)
	if command -v loginctl >/dev/null 2>&1; then
		while read -r i _; do [[ $i =~ ^[A-Za-z0-9]+$ ]] && ids+="$i "; done < <(loginctl list-sessions --no-legend --no-pager 2>/dev/null)
		# shellcheck disable=SC2086
		[[ -z $ids ]] || us_logind < <(
			LC_ALL=C loginctl show-session --no-pager $ids -p Id -p Name -p TTY -p RemoteHost -p Class -p State -p Timestamp 2>/dev/null
			printf '\n'
		)
	fi
	# Alpine keeps no utmp, but sshd names the account and terminal in its title.
	for ((i = 0; i < ${#PR_P[@]}; i++)); do
		[[ ${PR_C[i]} == sshd* ]] || continue
		l=""
		{ IFS= read -r -d '' l; } 2>/dev/null <"/proc/${PR_P[i]}/cmdline"
		[[ $l =~ ^sshd(-session)?:\ ([^@[:space:]]+)@((pts/[0-9]+,?)+) ]] || continue
		u=${BASH_REMATCH[2]}
		for t in ${BASH_REMATCH[3]//,/ }; do
			for ((j = 0; j < ${#NS_T[@]}; j++)); do [[ ${NS_T[j]} == "$t" ]] && t=""; done
			[[ -z $t ]] || us_ses_add "$u" "$t" "" "" "" ""
		done
	done
	local -a m=()
	for ((i = 0; i < ${#NS_U[@]}; i++)); do
		mine=0
		if { [[ -n ${NS_T[i]} ]] && us_in "${NS_T[i]}" "$MY_TTY"; } || { [[ -n ${NS_D[i]} ]] && us_in "${NS_D[i]}" "$MY_ID"; }; then mine=1; fi
		# A second terminal of the same logind session ends with it.
		((mine)) && [[ -n ${NS_D[i]} ]] && MY_ID+="${NS_D[i]} "
		((mine)) && any=1
		m+=("$mine")
	done
	l=${NT_SSH_FROM:-}
	for ((i = 0; i < ${#NS_U[@]}; i++)); do
		mine=${m[i]} np=0 cmd="" t=${NS_T[i]} u=${NS_U[i]}
		[[ -n ${NS_D[i]} ]] && us_in "${NS_D[i]}" "$MY_ID" && mine=1
		us_in "$u" "$MY_ALL" && ((mine == 0)) && mine=2
		# Not one of them is surely ours: then it may be any of this account, or from our address.
		if ((mine == 0 && any == 0)) && { us_in "$u" "$MY_VIA" || [[ $u == "${op:-$OP}" || $u == "${me:-$ME}" ]] || [[ -n $l && ${NS_F[i]} == "$l" ]]; }; then mine=2; fi
		for ((k = 0; k < ${#PR_P[@]}; k++)); do
			[[ -n $t && ${PR_T[k]} == "$t" ]] || continue
			np=$((np + 1)) cmd=${PR_C[k]}
		done
		for c in u t; do us_clean "$c" "${!c}"; done
		us_clean k "${NS_F[i]}"
		us_clean c "${NS_W[i]}"
		printf 'Y|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$u" "$t" "$k" "$c" "${NS_I[i]}" "${NS_D[i]}" "$mine" "$np" "$cmd"
	done
	printf 'B|%s\n' "${MY_VIA# }"
}

us_quser() { nt_nopc quser 2>/dev/null; } # Home editions of Windows do not have it

us_win_sessions() { # quser on stdin -> Y lines ; ">" marks the session it ran in
	local l u t id st idle when m n=0
	while IFS= read -r l; do
		l=${l%$'\r'}
		n=$((n + 1))
		((n == 1)) && continue # the headings, in the system's language
		m=0
		[[ $l == '>'* ]] && m=1
		u=${l:1:21}
		u=${u%"${u##*[![:space:]]}"}
		read -r t id st idle when <<<"${l:22}"
		# A disconnected session has no name, so its number comes first.
		[[ $t =~ ^[0-9]+$ && ! $id =~ ^[0-9]+$ ]] && read -r id st idle when <<<"${l:22}" && t=""
		[[ -n $u && $id =~ ^[0-9]+$ ]] || continue
		case $idle in none | .) idle=active ;; esac
		us_clean u "$u"
		us_clean when "$when"
		printf 'Y|%s|%s||%s|%s|%s|%s|0|%s\n' "$u" "$t" "$when" "$idle" "$id" "$m" "$st"
	done
}

# --- Last logins, lockouts, second factors --------------------------------------
# shellcheck disable=SC2016
US_AWK='
function civ(y, m, d,  a, e, f) { if (m <= 2) y--; a = int(y / 400); e = y - a * 400
	f = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
	return a * 146097 + e * 365 + int(e / 4) - int(e / 100) + f - 719468 }
function mon(s) { return int((index("JanFebMarAprMayJunJulAugSepOctNovDec", s) + 2) / 3) }
'
us_root() { # cmd… : a read-only command that needs root: as root, through sudo after S, else 1
	if ((${EUID:-1} == 0)); then
		"$@" 2>/dev/null
	elif ((SUDO_SCAN)) && command -v sudo >/dev/null 2>&1; then
		sudo -n "$@" 2>/dev/null
	else return 1; fi
}

us_last_days() { # the last login of every account with its year -> M lines, and B2 (records since)
	{
		LC_ALL=C lastlog 2>/dev/null || LC_ALL=C lastlog2 2>/dev/null
		printf '@@\n'
		LC_ALL=C last -F -w 2>/dev/null
	} | us_last_parse
}

us_last_parse() { # lastlog, "@@", last -F on stdin
	LC_ALL=C awk "$US_AWK"'
$1 == "@@" { w = 1; next }
!w && /\*\*Never logged in\*\*/ { never[$1] = 1; next }
w && $1 ~ /^(reboot|shutdown|runlevel|btmp)$/ { next }
{
	for (i = 2; i <= NF - 4; i++) if ($i ~ /^(Mon|Tue|Wed|Thu|Fri|Sat|Sun)$/ && mon($(i + 1)) && $(i + 3) ~ /:/) break
	if (i > NF - 4) next
	y = $(i + 4)
	if (y !~ /^[0-9]+$/ || length(y) != 4) y = $(i + 5)
	if (y !~ /^[0-9]+$/ || length(y) != 4) next
	d = civ(y, mon($(i + 1)), $(i + 2))
	if (w && /^wtmp.* begins /) { since = d; next }
	if (!($1 in at) || d > at[$1]) at[$1] = d
}
END {
	for (u in at) print "M|" u "|" at[u]
	for (u in never) if (!(u in at)) print "M|" u "|0"
	if (since) print "M||" since
}'
}

us_pam() { # the files in /etc/pam.d on stdin as "@@service" + text -> Q (second factor) and J (lockout settings) lines
	LC_ALL=C awk '
/^@@/ { svc = substr($0, 3); next }
/^[ \t]*#/ { next }
{
	sub(/\r$/, "")
	m = ""
	for (i = 1; i <= NF; i++) if ($i ~ /pam_[a-z0-9_]+\.so$/) { m = $i; sub(/.*\//, "", m); break }
	if (m == "") next
	o = ""
	for (i++; i <= NF; i++) o = o (o == "" ? "" : " ") $i
	gsub(/\|/, "!", o)
	if (m ~ /^pam_(google_authenticator|oath|u2f|duo|yubico|rssh)\.so$/) print "Q|" svc "|" m "|" o
	if (m ~ /^pam_(faillock|tally2)\.so$/) print "J|" m "|" o
}'
}

us_lockouts() { # J lines -> F lines: the failed tries that count, per account
	local l tool="" deny=3 unl=600 root=0 o f="" now
	while IFS='|' read -r _ l o; do
		case $l in
		pam_faillock.so)
			if [[ $tool != faillock ]]; then
				tool=faillock
				[[ -r /etc/security/faillock.conf ]] && f=$(</etc/security/faillock.conf)
				while read -r l; do
					l=${l//[[:space:]]/}
					case $l in deny=[0-9]*) deny=${l#*=} ;; unlock_time=*) unl=${l#*=} ;; even_deny_root*) root=1 ;; esac
				done <<<"$f"
			fi
			;;
		pam_tally2.so) [[ -n $tool ]] || tool=pam_tally2 unl=0 deny=0 ;;
		*) continue ;;
		esac
		for l in $o; do
			case $l in deny=[0-9]*) deny=${l#*=} ;; unlock_time=*) unl=${l#*=} ;; even_deny_root) root=1 ;; esac
		done
	done <<<"$1"
	[[ -n $tool ]] || return 0
	[[ $deny =~ ^[0-9]+$ ]] || deny=3
	[[ $unl =~ ^[0-9]+$ ]] || unl=0 # "never"
	printf 'F|-|%s|%s|%s\n' "$deny" "$unl" "$tool"
	now=$(date '+%Y-%m-%d %H:%M:%S')
	us_root "$tool" | us_lock_parse "$tool" "$deny" "$unl" "$root" "$now"
}

us_lock_parse() { # tool deny unlock-seconds root-too now : faillock / pam_tally2 on stdin
	LC_ALL=C awk -v tool="$1" -v deny="$2" -v unl="$3" -v rt="$4" -v now="$5" "$US_AWK"'
function secs(s,  a) { split(s, a, /[-: ]/); return civ(a[1] + 0, a[2] + 0, a[3] + 0) * 86400 + a[4] * 3600 + a[5] * 60 + a[6] }
function out(u, n, at, src,  left) {
	left = ""
	if (deny > 0 && n >= deny && (u != "root" || rt)) {
		if (unl == 0) left = -1
		else { left = secs(at) + unl - secs(now); left = left > 0 ? int((left + 59) / 60) : "" }
	}
	gsub(/\|/, "!", src)
	print "F|" u "|" n "|" at "|" src "|" left
}
tool == "faillock" && NF == 1 && /:$/ { if (n) out(u, n, at, src); u = substr($1, 1, length($1) - 1); n = 0; next }
tool == "faillock" && $NF == "V" && $1 ~ /^[0-9]+-[0-9]+-[0-9]+$/ { n++; at = $1 " " $2; src = NF > 4 ? $4 : $3; next }
tool != "faillock" && $2 ~ /^[0-9]+$/ && $2 > 0 && $3 ~ /^[0-9]+\/[0-9]+\/[0-9]+$/ {
	split($3, a, "/")
	out($1, $2, "20" a[3] "-" a[1] "-" a[2] " " $4, $5)
}
END { if (n) out(u, n, at, src) }'
}

us_second() { # "user home" pairs… : does the account have a second factor set up -> T lines
	local u h
	local -a ask=()
	while (($# > 1)); do
		u=$1 h=$2
		shift 2
		if [[ -e $h/.google_authenticator ]]; then
			printf 'T|%s|yes\n' "$u"
		elif [[ -x $h || ! -d $h ]]; then
			printf 'T|%s|no\n' "$u"
		else
			ask+=("$u" "$h")
		fi
	done
	((${#ask[@]})) || return 0
	us_root sh -c 'while [ $# -gt 1 ]; do if [ -e "$2/.google_authenticator" ]; then echo "T|$1|yes"; else echo "T|$1|no"; fi; shift 2; done' sh "${ask[@]}"
	return 0
}

us_homes_job() { # the size and newest file of every home in HM_ARG (user home …) -> Z lines
	local -a a=("${HM_ARG[@]}")
	local i out
	prog_total $((${#a[@]} / 2))
	for ((i = 0; i < ${#a[@]}; i += 2)); do
		# shellcheck disable=SC2016
		local sh='r=0
k=$(du -skx "$1" 2>/dev/null) || r=1
if stat -c %Y / >/dev/null 2>&1; then f=-c; y=%Y; else f=-f; y=%m; fi
n=$(find "$1" -xdev -type f -exec stat $f $y {} + 2>/dev/null | awk "\$1 > m { m = \$1 } END { print m + 0 }")
echo "${k%%[!0-9]*}|$n|$r"'
		out=$(us_root sh -c "$sh" sh "${a[i + 1]}")
		[[ -n $out ]] || out=$(sh -c "$sh" sh "${a[i + 1]}")
		printf 'Z|%s|%s\n' "${a[i]}" "$out"
		prog_step
	done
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
function I($x) { if ($x) { $x.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) } else { 'Never' } }
function D($x) { if ($x) { $x.ToString('d') + ' ' + $x.ToString('T') } else { 'Never' } }
try { Get-LocalUser | Sort-Object Name | ForEach-Object { 'U|' + $_.Name + '|' + $(if ($_.Enabled) { 'Yes' } else { 'No' }) + '|' + ('' + $_.FullName).Replace('|', '!') + '|' + (D $_.PasswordLastSet) + '|' + (D $_.PasswordExpires) + '|' + (D $_.LastLogon) + '|' + (D $_.AccountExpires) + '|' + (I $_.LastLogon) } } catch { 'E|users' }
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
	printf 'O|windows|net|%s|%s|1|0|0|0|1|windows|1000|%s|Administrators|%s\n' "$me" "$me" \
		"$((${EPOCHSECONDS:-$(date +%s)} / 86400))" "$adm"
	d=$(mktemp -d "${TMPDIR:-/tmp}/us-win.XXXXXX" 2>/dev/null) || return 0
	local txt act full cmt pls pexp last aexp lday grp nm g
	if us_win_ps "$d"; then
		while IFS= read -r line; do
			line=${line%$'\r'}
			IFS='|' read -r t nm act full pls pexp last aexp lday <<<"$line"
			case $t in
			U)
				us_clean full "$full"
				printf 'U|%s|-|-|%s|%s|-|1|win|||||%s\n' "$nm" "$full" "C:/Users/$nm" \
					"active=$act;pwset=$pls;pwexp=$pexp;last=$last;exp=$aexp;lday=$lday"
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
	if command -v quser >/dev/null 2>&1; then us_quser | us_win_sessions; fi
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
	H_KEY=() H_VAL=() Q_SVC=() Q_MOD=() Q_OPT=()
	S_USER=() S_TTY=() S_FROM=() S_WHEN=() S_IDLE=() S_ID=() S_MINE=() S_NP=() S_WHAT=()
	US_VIA="" LL_SINCE="" FL_DENY="" FL_UNL="" FL_TOOL="" G_DIR=" "
	local -a D_N=() D_S=() M_N=() M_D=() F_N=() F_C=() F_L=() T_N=() T_V=()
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
		R) R_FILE+=("$a") R_LINE+=("$b") R_KIND+=("$c") R_WHO+=("$d") R_NOPW+=("$e") R_TEXT+=("${f//$'\t'/ }") ;;
		H) H_KEY+=("$a") H_VAL+=("$b") ;;
		A) la_u+=("$a") la_f+=("$b") la_m+=("$d") la_w+=("$f") ;;
		W) lw_u+=("$a") lw_t+=("$b") lw_f+=("$c") lw_w+=("$d") ;;
		X) lx_f+=("$a") lx_n+=("$b") lx_u+=("$c") lx_w+=("$d") ;;
		S) SESS_FP=$a SESS_USER=$b ;;
		D) if [[ $a == g ]]; then G_DIR+="$b "; else D_N+=("$b") D_S+=("$c"); fi ;;
		Y)
			S_USER+=("$a") S_TTY+=("$b") S_FROM+=("$c") S_WHEN+=("$d") S_IDLE+=("$e")
			S_ID+=("$f") S_MINE+=("${g:-2}") S_NP+=("${h:-0}") S_WHAT+=("$i")
			;;
		B) US_VIA=$a ;;
		M) if [[ -n $a ]]; then M_N+=("$a") M_D+=("$b"); else LL_SINCE=$b; fi ;;
		F) if [[ $a == - ]]; then FL_DENY=$b FL_UNL=$c FL_TOOL=$d; else F_N+=("$a") F_C+=("$b") F_L+=("$c|$d|$e"); fi ;;
		Q) Q_SVC+=("$a") Q_MOD+=("$b") Q_OPT+=("$c") ;;
		T) T_N+=("$a") T_V+=("$b") ;;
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
	us_facts
	us_review
	return 0
}

us_facts() { # the scan's per-account lines (the caller's arrays) -> U_DIR U_LL U_FC U_FL U_2FA U_NOW, by account
	local i j u n
	U_DIR=() U_LL=() U_FC=() U_FL=() U_2FA=() U_NOW=()
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		u=${U_NAME[i]}
		U_DIR[i]="" U_LL[i]="" U_FC[i]=0 U_FL[i]="" U_2FA[i]=""
		for ((j = 0; j < ${#D_N[@]}; j++)); do [[ ${D_N[j]} == "$u" ]] && U_DIR[i]=${D_S[j]}; done
		for ((j = 0; j < ${#M_N[@]}; j++)); do [[ ${M_N[j]} == "$u" ]] && U_LL[i]=${M_D[j]}; done
		for ((j = 0; j < ${#F_N[@]}; j++)); do [[ ${F_N[j]} == "$u" ]] && U_FC[i]=${F_C[j]} U_FL[i]=${F_L[j]}; done
		for ((j = 0; j < ${#T_N[@]}; j++)); do [[ ${T_N[j]} == "$u" ]] && U_2FA[i]=${T_V[j]}; done
		n=0
		for ((j = 0; j < ${#S_USER[@]}; j++)); do [[ ${S_USER[j]} == "$u" ]] && n=$((n + 1)); done
		U_NOW[i]=$n
		# The auth log knows later logins than lastlog when sshd runs without it.
		for ((j = 0; j < ${#la_u[@]}; j++)); do
			[[ ${la_u[j]} == "$u" ]] && dt_from_iso "${la_w[j]:0:10}" && ((CIV > ${U_LL[i]:-0})) && U_LL[i]=$CIV
		done
		if [[ $UOS == windows ]]; then
			us_wfield lday "${U_WIN[i]}" # net's own date is in the system's format
			if [[ $WF == Never ]]; then
				U_LL[i]=0
			elif dt_from_iso "$WF"; then
				U_LL[i]=$CIV
			fi
		fi
		((n)) && U_LL[i]=$TODAY
	done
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
			case ${U_STATE[$i]} in locked | expired | disabled | directory | "empty pw" | "no login") ;; *) m=1 ;; esac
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

# --- What a sudo rule really gives, and the account review ------------------------
RISK=() # us_cmd_risk: "program: why it is more than one command"
us_cmd_risk() { # command list [depth] -> RISK ; empty = nothing known to lead further
	local c=$1 t b a w r d=${2:-0} any fix
	local re_tag='^[A-Z_]+[[:space:]]*:[[:space:]]*(.*)$' re_opt='^[A-Z_]+=[^[:space:]]+[[:space:]]+(.*)$'
	((d)) || RISK=()
	((d > 5)) && return 0
	while [[ $c == *\(*\)* ]]; do
		t=${c%%\(*}
		c="$t${c#*\)}"
	done
	c=${c//\\,/ }
	while [[ -n $c ]]; do
		t=${c%%,*}
		if [[ $c == *,* ]]; then c=${c#*,}; else c=""; fi
		us_trim_to t "$t"
		while [[ $t =~ $re_tag || $t =~ $re_opt ]]; do t=${BASH_REMATCH[1]}; done
		[[ -n $t ]] || continue
		if [[ $t == '!'* ]]; then
			RISK+=("$t: an exclusion is easy to get around (a copy under another name)")
			continue
		elif [[ $t == ALL ]]; then
			continue # it says so itself
		elif [[ $t == sudoedit* ]]; then
			[[ $t == *[*?[]* ]] && RISK+=("$t: a wildcard in the path reaches other files")
			continue
		elif [[ $t =~ ^[A-Z][A-Z0-9_]*$ ]]; then
			a=""
			for ((r = 0; r < ${#R_KIND[@]}; r++)); do
				[[ ${R_KIND[r]} == alias && ${R_TEXT[r]} == Cmnd_Alias* ]] || continue
				us_nocomment "${R_TEXT[r]#Cmnd_Alias}"
				us_trim_to b "${NC%%=*}"
				[[ $b == "$t" ]] && a=${NC#*=}
			done
			[[ -n $a ]] && us_cmd_risk "$a" $((d + 1))
			continue
		fi
		b=${t%%[[:space:]]*}
		a=""
		[[ $t == "$b" ]] || us_trim_to a "${t#"$b"}"
		w=${b##*/}
		if [[ $b == */ ]]; then
			RISK+=("$b: every program in that folder")
			continue
		elif [[ $b == *[*?[]* ]]; then
			RISK+=("$b: a wildcard in the program name matches others")
			continue
		fi
		# any: the caller chooses the arguments; fix: they are fixed.
		any=0 fix=1
		[[ -z $a || $a == *[*?[]* ]] && any=1 fix=0
		[[ $a == '""' ]] && fix=0
		case $w in
		sh | bash | dash | ash | ksh* | mksh | zsh | fish | csh | tcsh | busybox)
			((fix)) || RISK+=("$w: a shell")
			;;
		su | sudo | doas | pkexec | runuser | setpriv | visudo) RISK+=("$w: leads to every command") ;;
		vi | vim | vim.* | nvim | view | nano | pico | emacs* | ed | ex | joe | jed | mcedit | micro | ne | rvim)
			RISK+=("$w: an editor, it can start a shell (sudoedit FILE does not)")
			;;
		less | more | most | pg | man | info | top | htop | mysql | psql | sqlite3 | mongo | gdb | ftp | sftp | telnet)
			RISK+=("$w: it can start a shell from its own prompt")
			;;
		journalctl | systemctl)
			[[ $a == *--no-pager* ]] && ((fix)) && continue
			if [[ $w == journalctl || $a == status* ]]; then
				RISK+=("$w: shows its output in a pager, which can start a shell (add --no-pager)")
			elif ((any)); then
				RISK+=("$w: the caller chooses the arguments, also 'edit' and 'link'")
			fi
			;;
		python* | perl* | ruby* | node | nodejs | lua* | php* | awk | gawk | mawk | tclsh* | expect | irb | R | java)
			((fix)) || RISK+=("$w: an interpreter, it runs any code")
			;;
		env | xargs | find | nice | nohup | timeout | time | watch | strace | ltrace | ionice | setsid | stdbuf | flock | \
			nsenter | chroot | unshare | taskset | script | tmux | screen | at | batch | crontab | systemd-run | start-stop-daemon | \
			docker | podman | nerdctl | lxc | incus | virsh | kubectl | ssh | scp | rsync | git | tar | zip | cpio | make | \
			apt | apt-get | dpkg | yum | dnf | rpm | zypper | pacman | apk | pip* | npm | gem | snap | tcpdump | nmap | socat | nc | ncat)
			((any)) && RISK+=("$w: it can run any other program")
			;;
		tee | cp | mv | dd | install | ln | chmod | chown | chgrp | sed | rm | cat | curl | wget | patch | mount | \
			usermod | useradd | adduser | groupmod | gpasswd | passwd | chpasswd | chage | vipw | service | insmod | modprobe)
			((any)) && RISK+=("$w: with arguments of the caller's choice it can take the machine over")
			;;
		*)
			if [[ $a == *[*?[]* ]]; then
				RISK+=("$w: a wildcard also matches blanks, so the caller can add arguments")
			fi
			;;
		esac
	done
	return 0
}

us_idle_days() { # -> IDLE_N, days without a login that make an account unused
	IDLE_N=${USERS_IDLE_DAYS:-90}
	[[ $IDLE_N =~ ^[1-9][0-9]{0,4}$ ]] || IDLE_N=90
}

us_rev_add() { V_KIND+=("$1") V_WHO+=("$2") V_CODE+=("$3") V_TEXT+=("$4") V_UI+=("$5"); } # finding who code text user-index

us_review() { # the account review -> V_*, worst first
	local i j k n st u who p0
	V_KIND=() V_WHO=() V_CODE=() V_TEXT=() V_UI=()
	us_idle_days
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		u=${U_NAME[i]}
		[[ ${U_STATE[i]} == "empty pw" ]] && us_rev_add "empty pw" "$u" r "no password is needed to log in" "$i"
		[[ ${U_UID[i]} == 0 && $u != root ]] && us_rev_add "uid 0" "$u" r "a second account with every right of root" "$i"
	done
	for ((i = 0; i < ${#R_KIND[@]}; i++)); do
		[[ ${R_KIND[i]} == rule ]] && ((${R_HOST[i]:-0} != 1)) || continue
		us_nocomment "${R_TEXT[i]}"
		us_cmd_risk "${NC#*=}"
		((${#RISK[@]})) || continue
		us_rev_add "sudo" "${R_WHO[i]}" y "${R_FILE[i]##*/}:${R_LINE[i]} gives more than it says: ${RISK[0]}" -1
	done
	# One key, several accounts: whoever holds it can be any of them.
	for ((i = 0; i < ${#K_B64[@]}; i++)); do
		((K_OFF[i])) && continue
		who=" ${K_USER[i]} "
		for ((j = 0; j < ${#K_B64[@]}; j++)); do
			[[ ${K_B64[j]} == "${K_B64[i]}" ]] && ((! K_OFF[j])) || continue
			((j < i)) && who="" && break
			[[ $who == *" ${K_USER[j]} "* ]] || who+="${K_USER[j]} "
		done
		n=0
		for k in $who; do n=$((n + 1)); done
		((n > 1)) || continue
		who=${who# }
		us_rev_add "shared key" "${who%% *} +$((n - 1))" y "${K_CMT[i]:-${K_FP[i]}} opens: ${who% }" -1
	done
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		((U_HUMAN[i])) || continue
		u=${U_NAME[i]}
		p0=d
		[[ -n ${U_SUDO[i]} ]] && ((U_LIM[i] != 1)) && p0=y
		case ${U_STATE[i]} in locked | expired | disabled | "no login" | "no passwd") continue ;; esac
		if [[ ${U_LL[i]} == 0 ]]; then
			[[ ${U_UID[i]} == 0 ]] || us_rev_add "never in" "$u" "$p0" "never logged in" "$i"
		elif [[ -n ${U_LL[i]} ]] && ((TODAY - U_LL[i] >= IDLE_N)); then
			us_rev_add "unused" "$u" "$p0" "no login for $((TODAY - U_LL[i])) days" "$i"
		elif [[ -z ${U_LL[i]} && -n $LL_SINCE && ${U_UID[i]} != 0 ]] && ((TODAY - LL_SINCE >= IDLE_N)); then
			dt_to_iso "$LL_SINCE"
			us_rev_add "unused" "$u" "$p0" "no login since the records begin ($DT)" "$i"
		fi
	done
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		((U_HUMAN[i])) && [[ -n ${U_SUDO[i]} ]] && ((U_LIM[i] != 1)) && us_rev_add "admin" "${U_NAME[i]}" g "${U_SUDO[i]}" "$i"
	done
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		((U_HUMAN[i])) || continue
		st=${U_STATE[i]} k=0
		if [[ $UOS == windows ]]; then
			us_wfield pwexp "${U_WIN[i]}"
			[[ $WF == Never && $st != disabled ]] && k=1
		elif [[ $UOS == linux && ${U_PWTXT[i]} == set* ]]; then
			case $st in locked | expired | "no login" | "must chg") continue ;; esac
			[[ ! ${U_MAX[i]} =~ ^[0-9]+$ ]] || ((U_MAX[i] >= 99999)) && k=1
		fi
		((k)) && us_rev_add "no pw limit" "${U_NAME[i]}" d "the password never expires" "$i"
	done
	return 0
}

us_last_text() { # user index -> LLT, the day of the last login in words
	case ${U_LL[$1]:-} in
	0) LLT="never" ;;
	"") LLT="not known" ;;
	*)
		dt_to_iso "${U_LL[$1]}"
		LLT="$DT ($((TODAY - U_LL[$1])) d ago)"
		((U_LL[$1] >= TODAY)) && LLT="$DT (today)"
		;;
	esac
	return 0
}

us_2fa_text() { # user index -> TFT TFC : the second factor of an account, "" = nothing known here
	local j svc="" nul=0 on=0
	TFT="" TFC=d
	for ((j = 0; j < ${#Q_SVC[@]}; j++)); do
		[[ ${Q_MOD[j]} == pam_google_authenticator.so && " ${Q_OPT[j]} " != *" secret="* ]] || {
			svc+="${svc:+, }${Q_SVC[j]}"
			on=2
			continue
		}
		((on)) || on=1
		svc+="${svc:+, }${Q_SVC[j]}"
		[[ " ${Q_OPT[j]} " == *" nullok "* ]] && nul=1
	done
	case ${U_2FA[$1]:-} in
	yes)
		if ((on)); then TFT="set up · asked by $svc" TFC=g; else TFT="set up, but no PAM line asks for it" TFC=y; fi
		;;
	no)
		if ((on == 2)); then
			TFT="asked by $svc (its secrets are not in the home folder)"
		elif ((on && nul)); then
			TFT="not set up · $svc lets it in without" TFC=y
		elif ((on)); then
			TFT="not set up, but $svc asks for it: password logins fail" TFC=y
		else TFT="none"; fi
		;;
	*) [[ $UOS == linux ]] && TFT="unknown (S reads it as root)" ;;
	esac
	return 0
}

us_fail_text() { # user index -> FLT FLC FLK : failed tries that count for a lockout (FLK 1 = locked out now)
	local at from left
	FLT="" FLC=d FLK=0
	((${U_FC[$1]:-0})) || return 0
	IFS='|' read -r at from left <<<"${U_FL[$1]}"
	us_keyword "${U_FC[$1]}" "failed login"
	FLT=$KW
	((FL_DENY)) && FLT+=" of $FL_DENY"
	FLT+=" · last $at${from:+ from $from}"
	FLC=y
	case $left in
	"") ;;
	-1) FLT="locked out until reset · $FLT" FLC=r FLK=1 ;;
	*) FLT="locked out for $left min more · $FLT" FLC=r FLK=1 ;;
	esac
	return 0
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
	if [[ $p == dir ]]; then
		UST=directory UPW="kept by the directory" UEX="see the directory"
		((nolog)) && UST="no login" UCODE=d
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
	homes)
		if ((rc == 0)); then us_homes_apply <"$BG_OUT"; else toast "the home folders could not be measured" "$RE"; fi
		build_list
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
	0) COLH=(USER STATE RIGHTS UID:6:r KEYS:4:r SIZE:7:r CHANGED:10 "LAST LOGIN:20:n" "FULL NAME:22" GROUPS:34 SHELL:18 HOME:26) ;;
	1) COLH=(GROUP MEMBERS GID "WHO:48" SUDO:20) ;;
	2) COLH=(KEY TYPE USER OPTIONS:24 "FINGERPRINT:24" FILE:40) ;;
	3) COLH=("WHO / FROM" "HOW" RESULT "WHEN:24:n" "TRIED:36") ;;
	4) COLH=(RULE KIND FILE LINE:4:r WHO:20) ;;
	5) COLH=("WHO" IDLE TERMINAL "FROM:24" "SINCE:16:n" PROGS:5:r "RUNNING:16" LOGIND:7:r) ;;
	6) COLH=(WHO FINDING "LAST IN" "WHAT:70") ;;
	esac
}

us_home_of() { # user index -> HMK (KB, "" = not measured) HMD (newest file) HMP (1 = not all of it could be read)
	local j
	HMK="" HMD="" HMP=0
	for ((j = 0; j < ${#HM_N[@]}; j++)); do
		[[ ${HM_N[j]} == "${U_NAME[$1]}" ]] || continue
		HMK=${HM_KB[j]} HMD=${HM_T[j]} HMP=${HM_PART[j]}
	done
	return 0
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
		local sz=""
		us_home_of "$i"
		[[ -n $HMK ]] && kb_human "$HMK" && sz=$KBH
		ROWC=("${U_UID[i]}" "${U_KEYS[i]}" "$sz" "$HMD" "$a" "${U_GECOS[i]%%,*}" "${U_GROUPS[i]}" "${U_SHELL[i]##*/}" "${U_HOME[i]}")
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
	5)
		a=${S_NP[i]}
		((a)) || a=""
		ROWC=("${S_FROM[i]:-local}" "${S_WHEN[i]}" "$a" "${S_WHAT[i]}" "${S_ID[i]}")
		;;
	6) ROWC=("${V_TEXT[i]}") ;;
	esac
}

build_list() {
	F_IDX=() F_NAME=() F_ST=() F_DC=() F_AUX=() F_MK=()
	NMARK=0
	local i n code aux nocase=0 h=0 nm
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do ((U_HUMAN[i] || SHOW_SYS)) && h=$((h + 1)); done
	CNT=("$h" "${#G_NAME[@]}" "${#K_USER[@]}" "${#L_KIND[@]}" "${#R_KIND[@]}" "${#S_USER[@]}" "${#V_KIND[@]}")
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
				n=${U_STATE[$i]} code=${U_CODE[$i]}
				us_fail_text "$i"
				((FLK)) && [[ $code == g ]] && n="locked out" code=y
				add_row "$i" "${U_NAME[$i]}" "$n" "$code" "$aux" \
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
		5)
			for ((i = 0; i < ${#S_USER[@]}; i++)); do
				nm=${S_USER[$i]} code=g n=${S_IDLE[$i]:-open}
				case ${S_MINE[$i]} in 1) nm+=" (you)" ;; 2) nm+=" (you?)" ;; esac
				[[ $n == ">1 day" ]] && code=y
				add_row "$i" "$nm" "$n" "$code" "${S_TTY[$i]:--}" "$nm ${S_TTY[$i]} ${S_FROM[$i]} ${S_WHAT[$i]}"
			done
			;;
		6)
			for ((i = 0; i < ${#V_KIND[@]}; i++)); do
				aux=""
				if ((V_UI[i] >= 0)); then
					aux=${U_LL[${V_UI[$i]}]}
					case $aux in "") ;; 0) aux=never ;; "$TODAY") aux=today ;; *) aux="$((TODAY - aux)) d" ;; esac
				fi
				add_row "$i" "${V_WHO[$i]}" "${V_KIND[$i]}" "${V_CODE[$i]}" "$aux" "${V_WHO[$i]} ${V_KIND[$i]} ${V_TEXT[$i]}"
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
	6) PRIM="go to it" ;;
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
	5)
		DL+=("${DI}no sessions found${R}")
		DL+=("")
		if us_win; then
			dl_wrap "$TX" "Read with quser, which the Home editions of Windows do not have."
		else
			dl_wrap "$TX" "Read from who, logind and sshd's processes. In a container nobody is logged in."
		fi
		;;
	6)
		DL+=("${DI}nothing to review${R}")
		((SHADOW_OK)) || us_win || {
			DL+=("")
			dl_wrap "$TX" "Passwords, rules and keys of other accounts need root to read: press S."
		}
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
	us_2fa_text "$i"
	if [[ $TFT == none ]]; then
		det_field "2nd step" none
	elif [[ -n $TFT ]]; then
		us_dot_row "2nd step" "$TFC" "${TFT%% ·*}"
		[[ $TFT == *" · "* ]] && det_field "" "${TFT#* · }"
		[[ $TFC == g ]] && us_keys_skip_2fa && DL+=("${DI}a login with an SSH key is not asked for it${R}")
	fi
	[[ -n ${U_DIR[$i]} ]] && det_field source "${U_DIR[$i]} (not changed here)"
	det_sub "password"
	det_long status "${U_PWTXT[$i]:--}" 2
	us_pw_age "$i"
	us_fail_text "$i"
	[[ -n $FLT ]] && det_long tries "$FLT" 3
	det_field expires "${U_EXPTXT[$i]}"
	us_home_of "$i"
	if [[ -n $HMK ]]; then
		det_sub "home folder"
		kb_human "$HMK"
		v=$KBH
		((HMP)) && v="at least $v (S reads all of it)"
		det_field size "$v"
		det_field changed "${HMD:--}"
	fi
	det_sub "logins"
	((U_NOW[i])) && us_keyword "${U_NOW[$i]}" session && us_dot_row now g "$KW (sheet 6)"
	if [[ $UOS == windows ]]; then
		us_wfield last "${U_WIN[$i]}"
		det_field last "${WF:--}"
	else
		v=${U_LAST[$i]}
		[[ -n $v ]] || { us_last_text "$i" && v=$LLT; }
		det_field last "$v"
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
	((FLK)) && DL+=("${YE}locked out by failed logins — c clears them${R}")
	[[ ${U_STATE[$i]} == "empty pw" ]] && DL+=("${RE}empty password: anyone may log in${R}")
	cta_mark
	dl_cta "${U_CODE[$i]}" "${U_STATE[$i]}" "edit"
	local on=unlock off=lock
	us_win && on=enable off=disable
	if [[ ${U_STATE[$i]} == locked || ${U_STATE[$i]} == expired || ${U_STATE[$i]} == disabled ]]; then
		dl_keys "t|$on" "A|sudo" "K|add key" "P|password" "d|delete" "v|view"
	else
		dl_keys "t|$off" "A|sudo" "K|add key" "P|password" "d|delete" "v|view" "X|offboard"
	fi
}

us_keys_skip_2fa() { # 0 when sshd lets a key in without PAM's questions
	local j
	for ((j = 0; j < ${#H_KEY[@]}; j++)); do
		case ${H_KEY[j]} in [Aa]uthentication[Mm]ethods) [[ ${H_VAL[j]} == *keyboard-interactive* ]] && return 1 ;; esac
	done
	return 0
}

det_session() {
	local i=$1 c=g
	[[ ${S_IDLE[$i]} == ">1 day" ]] && c=y
	det_head "${S_USER[$i]}"
	det_state "$c" "${S_IDLE[$i]:-open}"
	det_field terminal "${S_TTY[$i]:-none}"
	det_field from "${S_FROM[$i]:-local}"
	det_field since "${S_WHEN[$i]:--}"
	[[ -n ${S_ID[$i]} ]] && det_field session "${S_ID[$i]}"
	if ((S_NP[i])); then
		us_keyword "${S_NP[$i]}" process
		det_field runs "${KW/processs/processes} · ${S_WHAT[$i]}"
	elif [[ -n ${S_WHAT[$i]} ]]; then
		det_field state "${S_WHAT[$i]}"
	fi
	if us_uidx "${S_USER[$i]}"; then
		[[ -n ${U_SUDO[$UI]} ]] && det_field sudo "${U_SUDO[$UI]}"
		det_field account "${U_STATE[$UI]}"
	fi
	case ${S_MINE[$i]} in
	1) DL+=("${A}this tool runs in it — it is never ended here${R}") ;;
	2)
		DL+=("")
		dl_wrap "$A" "This may be the session this tool runs in, so it is not ended here."
		;;
	esac
	cta_mark
	dl_cta "$c" "${S_IDLE[$i]:-open}" "view"
	if ((S_MINE[i])); then dl_keys "m|message"; else dl_keys "K|end it" "m|message"; fi
}

det_review() {
	local i=$1 u=${V_UI[$1]} n
	det_head "${V_WHO[$i]}"
	det_state "${V_CODE[$i]}" "${V_KIND[$i]}"
	dl_wrap "$TX" "${V_TEXT[$i]}"
	case ${V_KIND[$i]} in
	"empty pw") n="Set a password (P) or lock the account (t)." ;;
	"uid 0") n="Give it its own number and sudo instead: root's actions can then be told apart." ;;
	sudo) n="Name the exact command with its arguments, or a script that only root can change." ;;
	"shared key") n="One key per person: turn the others off on the KEYS sheet (t)." ;;
	"never in" | unused) n="Nobody uses it: lock it (t), or X takes a leaver off step by step." ;;
	"no pw limit") n="Only a finding where a rule asks for a limit; V on USERS shows the policy." ;;
	*) n="Check that this person still needs every right." ;;
	esac
	DL+=("")
	dl_wrap "$DI" "$n"
	if ((u >= 0)); then
		det_sub "account"
		det_field state "${U_STATE[$u]}"
		us_last_text "$u"
		det_field "last in" "$LLT"
		det_field sudo "${U_SUDO[$u]:-no}"
		us_2fa_text "$u"
		[[ -n $TFT ]] && det_field "2nd step" "${TFT%% ·*}"
		us_keyword "$((U_KEYS[u] - U_OFF[u]))" key
		det_field "ssh" "$KW"
	fi
	cta_mark
	dl_cta "${V_CODE[$i]}" "${V_KIND[$i]}" "go to it"
	dl_keys "v|whole report"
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
		dl_keys "v|log lines" "i|ban the address" "w|whose is it" "L|whole log"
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
	if [[ ${R_KIND[$i]} == rule ]]; then
		us_nocomment "${R_TEXT[$i]}"
		us_cmd_risk "${NC#*=}"
		((${#RISK[@]})) && det_sub "gives more than it says"
		for v in ${RISK[@]+"${RISK[@]}"}; do dl_wrap "$YE" "$v"; done
	fi
	[[ ${R_FILE[$i]} == /etc/sudoers.d/cli-toolbox-* ]] && DL+=("${DI}written by this tool${R}")
	cta_mark
	dl_cta "$code" "${R_KIND[$i]}" "view the file"
	if [[ ${R_FILE[$i]} == /etc/sudoers.d/* ]]; then
		dl_keys "e|edit (visudo)" "d|remove file" "T|check" "i|new rule" "H|sudo use"
	else
		dl_keys "e|edit (visudo)" "T|check" "i|new rule" "H|sudo use"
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
	5) det_session "$GI" ;;
	6) det_review "$GI" ;;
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
	0) KK=("i|new" "t|lock" "A|sudo" "K|key" "d|delete" "P|passwd" "S|as root" "p|system" "v|view" "c|clear fails" "X|offboard" "I|import" "M|measure" "V|policy" "E|expiry" "W|must chg" "n|rename") ;;
	1) KK=("i|new" "e|members" "d|delete" "n|rename" "v|view") ;;
	2) KK=("i|add" "t|on/off" "d|remove" "e|options" "v|view" "S|as root") ;;
	3) KK=("v|lines" "i|ban" "w|whose" "L|whole log" "S|as root") ;;
	4) KK=("i|new" "e|edit" "d|remove" "T|check" "v|view" "H|sudo use" "S|as root") ;;
	5) KK=("K|end" "m|message" "v|view") ;;
	6) KK=("v|report" "S|as root") ;;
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
	5)
		ST_C="  ${GR}●${R}${DI} logged in  ${R}${YE}●${R}${DI} idle for over a day${R}"
		ST_P="  ● logged in  ● idle for over a day"
		;;
	6)
		ST_C="  ${RE}●${R}${DI} act now  ${R}${YE}●${R}${DI} look at it  ${R}${GR}●${R}${DI} admin  ${R}${DI}○ note${R}"
		ST_P="  ● act now  ● look at it  ● admin  ○ note"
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
		*[[:space:]\"\'\$\>\<\|\;\&\*]* | "") SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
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
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      main action (footer shows it)"
		"${B}/${R}              search this sheet"
		"${B}r${R} ${DI}·${R} ${B}S${R}          refresh ${DI}·${R} rescan as root (sudo)"
		""
		"${A}users${R}          ${B}i${R} new ${DI}·${R} ${B}e${R} edit ${DI}·${R} ${B}d${R} delete ${DI}·${R} ${B}n${R} rename"
		"               ${B}t${R} lock/unlock ${DI}·${R} ${B}A${R} sudo ${DI}·${R} ${B}K${R} add SSH key"
		"               ${B}P${R} password ${DI}·${R} ${B}W${R} must change ${DI}·${R} ${B}E${R} expiry"
		"               ${B}c${R} clear failed logins ${DI}·${R} ${B}X${R} offboard ${DI}·${R} ${B}I${R} import"
		"               ${B}M${R} measure homes ${DI}·${R} ${B}V${R} policy ${DI}·${R} ${B}p${R} system accounts"
		"${A}groups${R}         ${B}i${R} new ${DI}·${R} ${B}e${R} members ${DI}·${R} ${B}n${R} rename ${DI}·${R} ${B}d${R} delete"
		"${A}keys${R}           ${B}i${R} add ${DI}·${R} ${B}t${R} on/off ${DI}·${R} ${B}e${R} options ${DI}·${R} ${B}d${R} remove"
		"${A}logins${R}         ${B}v${R} log lines ${DI}·${R} ${B}i${R} ban ${DI}·${R} ${B}w${R} whose ${DI}·${R} ${B}L${R} auth log"
		"${A}sudo${R}           ${B}i${R} new rule ${DI}·${R} ${B}e${R} visudo ${DI}·${R} ${B}d${R} remove ${DI}·${R} ${B}T${R} check ${DI}·${R} ${B}H${R} use"
		"${A}sessions${R}       ${B}K${R} end ${DI}·${R} ${B}m${R} message ${DI}·${R} ${B}v${R} view"
		"${A}review${R}         ${B}Enter${R} go to it ${DI}·${R} ${B}v${R} the whole report"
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
		if us_in "$1" "$US_VIA"; then
			GW="you came in through it (su or sudo) — it would lock you out"
			return 1
		fi
		if ((U_ADMIN[i])); then
			us_admins_but "$1"
			if ((NADM == 0)); then
				GW="the only local admin that can log in — give someone else sudo first"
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

us_edit_user() { # us_sel_user, for a change: a directory's accounts are not ours to edit
	us_sel_user || return 1
	[[ -n ${U_DIR[$UI]:-} ]] || return 0
	toast "$SU is kept by the directory (${U_DIR[$UI]}) — change it there" "$YE"
	return 1
}

us_local_group() { # name : 0 when it is ours to change, else a toast
	[[ $G_DIR == *" $1 "* ]] || return 0
	toast "the group $1 is kept by the directory — change it there" "$YE"
	return 1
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

us_make() { # name full-name shell home "groups" key only|password|both -> 1 not created ; MK_BAD 1 = a later step failed
	local name=$1 gec=$2 sh=$3 home=$4 grps=$5 auth=$6 a="" g
	local -a cmd
	MK_BAD=0
	case $TOOLSET in
	shadow)
		cmd=(useradd -m -d "$home" -s "$sh")
		[[ -n $gec ]] && cmd+=(-c "$gec")
		for g in $grps; do a+="${a:+,}$g"; done
		[[ -n $a ]] && cmd+=(-G "$a")
		us_x "${cmd[@]}" "$name" || return 1
		;;
	busybox)
		cmd=(adduser -D -h "$home" -s "$sh")
		[[ -n $gec ]] && cmd+=(-g "$gec")
		us_x "${cmd[@]}" "$name" || return 1
		for g in $grps; do us_x addgroup "$name" "$g" || MK_BAD=1; done
		;;
	dscl)
		cmd=(sysadminctl -addUser "$name" -shell "$sh" -home "$home")
		[[ -n $gec ]] && cmd+=(-fullName "$gec")
		[[ $auth != "key only" ]] && cmd+=(-password -)
		us_x "${cmd[@]}" || return 1
		for g in $grps; do us_x dseditgroup -o edit -a "$name" -t user "$g" || MK_BAD=1; done
		;;
	*)
		printf '  %sno useradd/adduser on this system.%s\n' "$RE" "$R"
		return 1
		;;
	esac
	if [[ $auth != "key only" && $TOOLSET != dscl ]]; then
		us_x passwd "$name" || MK_BAD=1
	elif [[ $auth == "key only" ]]; then
		# "!" reads as locked to sshd without PAM (Alpine): "*" = no password, not locked.
		if [[ $TOOLSET == shadow ]]; then
			us_x usermod -p '*' "$name" || MK_BAD=1
		elif [[ $TOOLSET == busybox ]]; then
			us_x sh -c 'printf "%s:*\n" "$1" | chpasswd -e' sh "$name" || MK_BAD=1
		fi
	fi
	U_NAME+=("$name") U_HOME+=("$home") U_GID+=("") U_UID+=("")
	return 0
}

user_new() {
	us_can_change || return
	local name gec sh home="" grps="" auth=password sudo key="" kl="" live="" base=/home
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
	us_make "$name" "$gec" "$sh" "$home" "$grps" "$auth" || {
		term_close "could not create $name" "$RE"
		return
	}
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
	us_edit_user || return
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

us_rm_home() { # home uid : BusyBox, whose deluser is done ; the account itself is gone by then
	local w=""
	case $1 in
	*/../* | */..) w="its path is not plain" ;;
	/home/?* | /var/home/?*) ;;
	*) w="not under /home" ;;
	esac
	# rm follows paths: a program of the account could swap a folder for a link meanwhile.
	if [[ -n $w ]]; then
		:
	elif grep -q "^Uid:.*[[:space:]]$2[[:space:]]" /proc/[0-9]*/status 2>/dev/null; then
		w="programs of uid $2 still run: end them, then delete it by hand"
	else
		us_root_way "$1" || w=$AK_WHY
	fi
	if [[ -z $w ]]; then us_x rm -rf -- "$1"; else printf '  %shome %s left in place (%s)%s\n' "$YE" "$1" "$w" "$R"; fi
}

user_delete() {
	us_edit_user || return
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
		us_x deluser "$u" && ((rmh)) && us_rm_home "${h%/}" "${U_UID[$i]}"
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
	us_edit_user || return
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
	us_edit_user || return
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
	us_edit_user || return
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
	us_edit_user || return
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
	us_edit_user || return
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
	us_edit_user || return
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
	us_local_group "${G_NAME[$GI]}" || return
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
	us_local_group "${G_NAME[$GI]}" || return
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
	us_local_group "${G_NAME[$GI]}" || return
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

# --- Sessions ---------------------------------------------------------------------
us_sel_ses() { # -> SI, the selected session; 1 when none
	((SHEET == 5)) && sel_gi || return 1
	SI=$GI
}

us_ses_fresh() { # user tty id : ask the system again -> FM (mine, as S_MINE) ; 1 = that session is gone
	local t a b d e f g h i j
	FM=2
	while IFS='|' read -r t a b d e f g h i j; do
		[[ $t == Y && $a == "$1" && $b == "$2" && $g == "$3" ]] || continue
		FM=${h:-2}
		return 0
	done < <(us_ses_read)
	return 1
}

us_ses_read() { # the sessions as they are now: Y and B lines
	local t="" i
	if us_win; then
		us_quser | us_win_sessions
		return
	fi
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do t+="${U_NAME[i]}:x:${U_UID[i]}:"$'\n'; done
	us_sessions "$t"
}

us_as() { # user cmd… : run_shown, as root unless the session is our own account's
	local u=$1
	shift
	if us_win || [[ $u == "$ME" ]]; then run_shown "$@"; else run_shown as_root "$@"; fi
}

us_tty_pids() { # tty -> TPIDS, the processes on that terminal now (never one of ours)
	local i
	TPIDS=""
	us_procs
	for ((i = 0; i < ${#PR_P[@]}; i++)); do
		[[ -n $1 && ${PR_T[i]} == "$1" ]] && ((PR_P[i] > 1 && PR_P[i] != $$)) && TPIDS+="${PR_P[i]} "
	done
	TPIDS=${TPIDS% }
}

us_ses_stop() { # user tty id : end that one session, asked for already -> 0 ended
	local u=$1 t=$2 id=$3 n
	if ! us_ses_fresh "$u" "$t" "$id"; then
		printf '  %sIt has ended already.%s\n' "$DI" "$R"
		return 0
	fi
	if ((FM)); then
		printf '  %sThis tool runs in that session (or may): it is not ended.%s\n' "$YE" "$R"
		return 1
	fi
	if us_win; then
		us_as "$u" nt_nopc logoff "$id" || return 1
	elif [[ -n $id ]]; then
		us_as "$u" loginctl terminate-session "$id" || return 1
	else
		us_tty_pids "$t"
		if [[ -z $TPIDS ]]; then
			printf '  %sNo process was found on its terminal (%s): nothing to end.%s\n' "$YE" "${t:-none}" "$R"
			return 1
		fi
		# A shell leaves on HUP, which is what a closed window sends; it ignores TERM.
		# shellcheck disable=SC2086
		us_as "$u" kill -s HUP $TPIDS
	fi
	[[ -n $GATE ]] && return 0
	for n in 1 2 3 4 5 6; do
		us_ses_fresh "$u" "$t" "$id" || return 0
		sleep 0.5 2>/dev/null || sleep 1
	done
	if [[ -n $id ]] || us_win; then
		printf '  %sIt is still listed after 3 s.%s\n' "$YE" "$R"
		return 1
	fi
	confirm_yes "  It is still there after 3 s. Force it (KILL)? [y/N] " || return 1
	# The question can wait for long: the terminal may belong to somebody else by now.
	us_ses_fresh "$u" "$t" "$id" || return 0
	((FM)) && return 1
	us_tty_pids "$t"
	[[ -n $TPIDS ]] || return 0
	# shellcheck disable=SC2086
	us_as "$u" kill -s KILL $TPIDS
	sleep 1
	! us_ses_fresh "$u" "$t" "$id"
}

us_ses_name() { # index -> SN, "bob on pts/3 from 10.0.0.5"
	SN="${S_USER[$1]}${S_TTY[$1]:+ on ${S_TTY[$1]}}${S_FROM[$1]:+ from ${S_FROM[$1]}}"
}

session_end() { # K on SESSIONS
	us_sel_ses || return
	local i=$SI u=${S_USER[$SI]} SN
	us_ses_name "$i"
	case ${S_MINE[$i]} in
	0) ;;
	1)
		toast "this tool runs in that session — refused" "$RE"
		return
		;;
	*)
		toast "this may be the session this tool runs in — refused" "$RE"
		return
		;;
	esac
	[[ $u == "$ME" ]] || us_can_change || return
	term_open "End session — $SN"
	printf '  since %s · %s process(es)%s\n' "${S_WHEN[$i]:-?}" "${S_NP[$i]}" "${S_WHAT[$i]:+ · ${S_WHAT[$i]}}"
	printf '  %sWork that is not saved there is lost.%s\n\n' "$YE" "$R"
	confirm_yes "  End the session of $SN? [y/N] " || {
		us_cancel
		return
	}
	if us_ses_stop "$u" "${S_TTY[$i]}" "${S_ID[$i]}"; then
		term_close "session of $SN ended" "$GR"
	else
		cli_done 1
		term_close "the session of $SN was not ended" "$RE"
	fi
}

session_message() { # m on SESSIONS
	us_sel_ses || return
	local i=$SI u=${S_USER[$SI]} t=${S_TTY[$SI]} m SN
	us_ses_name "$i"
	if ! us_win && [[ ! $t =~ ^(pts/[0-9]+|tty[A-Za-z0-9]+|console)$ ]]; then
		toast "this session has no terminal to write to" "$YE"
		return
	fi
	[[ $u == "$ME" ]] || us_can_change || return
	term_open "Message — $SN"
	ask m "  message  "
	ctl_clean m "$m"
	[[ -n ${m//[[:space:]]/} ]] || {
		us_cancel "nothing written."
		return
	}
	if ! us_ses_fresh "$u" "$t" "${S_ID[$i]}"; then
		us_cancel "That session has ended meanwhile." "the session has ended"
		return
	fi
	if us_win; then
		us_x nt_nopc msg "${S_ID[$i]}" "$m"
	else
		SHOWN_AS="write to /dev/$t: $m"
		# shellcheck disable=SC2016
		us_as "$u" sh -c 'printf "\r\n\007%s\r\n" "$2" >"/dev/$1"' sh "$t" "Message from $OP@${HOSTNAME%%.*}: $m"
	fi
	if ((RC)); then term_close "message not sent" "$RE"; else term_close "message sent to $u" "$GR"; fi
}

session_view() { # v / Enter on SESSIONS
	us_sel_ses || return
	local SN
	us_ses_name "$SI"
	term_open "Session — $SN"
	page us_view_session "$SI"
	term_close
}

us_view_session() { # index
	local i=$1 k
	if us_win; then
		us_quser
		return
	fi
	if [[ -n ${S_ID[$i]} ]]; then
		printf '$ loginctl session-status %s\n' "${S_ID[$i]}"
		loginctl session-status --no-pager "${S_ID[$i]}" 2>&1
		printf '\n'
	fi
	us_procs
	printf 'Processes on %s\n\n  %-8s %-8s %s\n' "${S_TTY[$i]:-no terminal}" PID PARENT PROGRAM
	for ((k = 0; k < ${#PR_P[@]}; k++)); do
		[[ -n ${S_TTY[$i]} && ${PR_T[k]} == "${S_TTY[$i]}" ]] && printf '  %-8s %-8s %s\n' "${PR_P[k]}" "${PR_PP[k]}" "${PR_C[k]}"
	done
	return 0
}

# --- Account review ---------------------------------------------------------------
review_go() { # Enter on REVIEW: to the account, the key or the rule behind the finding
	((SHEET == 6)) && sel_gi || return
	local i=$GI u=${V_UI[$GI]} k s=0 want=""
	case ${V_KIND[$i]} in
	sudo)
		s=4
		for ((k = 0; k < ${#R_KIND[@]}; k++)); do [[ "${V_TEXT[$i]}" == "${R_FILE[k]##*/}:${R_LINE[k]} "* ]] && want=$k; done
		;;
	"shared key")
		s=2
		for ((k = ${#K_USER[@]} - 1; k >= 0; k--)); do [[ "${V_TEXT[$i]}" == "${K_CMT[k]:-${K_FP[k]}} opens: "* ]] && want=$k; done
		;;
	*)
		want=$u
		((U_HUMAN[u])) || SHOW_SYS=1
		;;
	esac
	QUERY=""
	set_sheet "$s"
	[[ -n $want ]] && cli_sel "$want"
	return 0
}

review_view() { # v on REVIEW: everything as one text
	term_open "Account review"
	page us_report
	term_close
}

us_report() { # the account review as text (also in --list)
	local i k any t w
	us_idle_days
	printf 'ACCOUNT REVIEW  %s\n' "${HOSTNAME:-}"
	dt_to_iso "$TODAY"
	printf '%s · unused = no login for %s days (USERS_IDLE_DAYS)\n' "$DT" "$IDLE_N"
	[[ $UOS == linux ]] && ((! SHADOW_OK || ! SUDOERS_OK)) && printf 'Passwords, sudo rules and keys of other accounts need root: this is not complete.\n'
	[[ $UOS == macos ]] && printf 'macOS keeps no year with its logins: unused accounts are not found here.\n'
	for k in "empty pw|Accounts without a password" "uid 0|More accounts with the rights of root" "sudo|Sudo rules that give more than they say" \
		"shared key|One SSH key on several accounts" "never in|Never logged in" "unused|Not used any more" \
		"no pw limit|Passwords that never expire" "admin|Administrators"; do
		any=0
		for ((i = 0; i < ${#V_KIND[@]}; i++)); do
			[[ ${V_KIND[i]} == "${k%%|*}" ]] || continue
			((any)) || printf '\n%s\n' "${k#*|}"
			any=1
			t=${V_TEXT[i]}
			if [[ ${V_KIND[i]} == admin ]]; then
				us_last_text "${V_UI[i]}"
				us_2fa_text "${V_UI[i]}"
				t+=" · last login $LLT · ${U_STATE[${V_UI[i]}]}"
				[[ $UOS == linux && -n $TFT ]] && t+=" · second factor: ${TFT%% ·*}"
			fi
			w=${V_WHO[i]}
			printf '  %-20s %s\n' "${w//[[:cntrl:]]/?}" "${t//[[:cntrl:]]/?}"
		done
	done
	((${#V_KIND[@]})) || printf '\nNothing found.\n'
	return 0
}

# --- Lockouts, homes, policy --------------------------------------------------------
user_unlock_fails() { # c : forget the failed logins of an account (faillock / pam_tally2)
	us_edit_user || return
	local u=$SU i=$UI
	if [[ -z $FL_TOOL ]]; then
		toast "no lockout after failed logins is set up here (pam_faillock)" "$YE"
		return
	fi
	if ((IS_ROOT == 0 && SUDO_SCAN == 0)); then
		toast "the failed logins are readable by root only: press S first" "$YE"
		return
	fi
	if ((U_FC[i] == 0)); then
		if ((CLI_ON)); then cli_same "$u has no failed logins"; else toast "$u has no failed logins" "$DI"; fi
		return
	fi
	us_can_change || return
	term_open "Clear failed logins — $u"
	run_read as_root "$FL_TOOL" --user "$u"
	us_fail_text "$i"
	printf '  %s%s%s\n' "$YE" "$FLT" "$R"
	printf '  %sSomebody else may be guessing: look at the source before you let it try again.%s\n\n' "$DI" "$R"
	confirm_yes "  Forget them and let $u log in again? [y/N] " || {
		us_cancel
		return
	}
	us_x "$FL_TOOL" --user "$u" --reset
	if ((RC)); then term_close "could not reset $u" "$RE"; else term_close "$u may log in again" "$GR"; fi
}

homes_measure() { # M : how big the home folders are and when something changed there
	action_busy && return
	local i
	HM_ARG=()
	if us_win; then
		toast "home folders are measured on Linux and macOS only" "$YE"
		return
	fi
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		((U_HUMAN[i] && U_HOMEOK[i])) && [[ ${U_HOME[i]} == /?* ]] && HM_ARG+=("${U_NAME[i]}" "${U_HOME[i]}")
	done
	((${#HM_ARG[@]})) || {
		toast "no home folders found" "$YE"
		return
	}
	BUSY_MSG="measuring home folders…"
	JOB=homes
	prog_begin
	bg_start us_homes_job && return
	JOB=""
	us_homes_apply <<EOF
$(us_homes_job)
EOF
	prog_end
	build_list
}

us_homes_apply() { # Z|user|kb|newest (epoch)|1 = not all of it
	local t u k n r p=0
	HM_N=() HM_KB=() HM_T=() HM_PART=()
	while IFS='|' read -r t u k n r; do
		[[ $t == Z && $k =~ ^[0-9]+$ ]] || continue
		DT=""
		[[ $n =~ ^[0-9]+$ ]] && ((n > 0)) && dt_to_iso $((n / 86400))
		HM_N+=("$u") HM_KB+=("$k") HM_T+=("$DT") HM_PART+=("${r:-0}")
		((${r:-0})) && p=$((p + 1))
	done
	us_keyword "${#HM_N[@]}" "home folder"
	if ((p)); then toast "$KW measured, $p only in part (S reads them as root)" "$YE"; else toast "$KW measured" "$GR"; fi
}

policy_view() { # V : the password rules of this machine, and a change of four of them (Linux)
	local what opt="nothing|change it" WF_DIR=$US_BACKUPS
	term_open "Password policy"
	page us_view_policy
	if [[ $UOS == linux ]]; then
		us_pol_load
		if [[ ${POL_OFF[*]} != *::* ]]; then
			printf '  Nothing can be changed here:\n'
			printf '    %s\n' "${POL_OFF[0]#:}" "${POL_OFF[1]#:}" "${POL_OFF[2]#:}"
			term_close
			return
		fi
		wf_backups 'login.defs.[0-9]*' 'pwquality.conf.[0-9]*' 'faillock.conf.[0-9]*'
		[[ -z $WF_LIST ]] || opt+="|undo a change"
		form_new
		form_add what "the policy" pick nothing "" "$opt"
		if form_run Continue; then
			case $what in
			change*) policy_edit ;;
			undo*) policy_undo ;;
			*) term_close ;;
			esac
			return
		fi
	fi
	term_close
}

# The four values that V can change: minlen, PASS_MAX_DAYS, deny, unlock_time.
POL_KEY=(minlen PASS_MAX_DAYS deny unlock_time)
POL_FILE=(/etc/security/pwquality.conf /etc/login.defs /etc/security/faillock.conf /etc/security/faillock.conf)
POL_DEF=(8 99999 3 600)
POL_TEXT=() # the files as read
POL_SET=()  # what the file says, "" = nothing
POL_CUR=()  # what the form starts with
POL_NOW=()  # what counts
POL_FROM=() # where that stands
POL_NOTE=() # why the file's value has no effect, "" = it has
POL_OFF=()  # "::" can be changed, else ":why not"
POL_ROOT="" # where root's lockout is switched on
POL_MINAGE=0

us_pol_val() { # text key -> PVAL, the last value of that key ; 1 = not set
	local l k ic=0
	PVAL=""
	shopt -q nocasematch && ic=1
	[[ $2 == minlen ]] && shopt -s nocasematch # as libpwquality does
	while read -r l; do
		l=${l%%#*}
		k=${l%%[[:space:]=]*}
		[[ $k == "$2" ]] || continue
		PVAL=${l:${#k}}
		PVAL=${PVAL//=/ }
		us_trim_to PVAL "$PVAL"
		[[ -n $PVAL ]] || PVAL=yes
	done <<<"$1"
	((ic)) || shopt -u nocasematch
	[[ -n $PVAL ]]
}

us_pol_pam() { # module -> PAMO, "file option option…" per line in /etc/pam.d that loads it ; 1 = none does
	local f l
	PAMO=""
	for f in /etc/pam.d/*; do
		case $f in *.dpkg-* | *.rpm* | *.bak | *.orig | *~) continue ;; esac
		[[ -f $f && -r $f ]] || continue
		while IFS= read -r l; do
			us_trim_to l "${l//[[:space:]]/ }"
			[[ $l != \#* && "$l " == *"$1.so "* ]] && PAMO+="${f##*/} ${l#*"$1".so}"$'\n'
		done <"$f"
	done
	[[ -n $PAMO ]]
}

us_pol_arg() { # option -> PVAL PARGF, its last value in PAMO and the file ; 1 = not there
	local l w
	PVAL="" PARGF=""
	while IFS= read -r l; do
		set -f
		for w in ${l#* }; do
			case $w in "$1") PVAL=yes PARGF=${l%% *} ;; "$1="*) PVAL=${w#*=} PARGF=${l%% *} ;; esac
		done
		set +f
	done <<<"$PAMO"
	[[ -n $PVAL ]]
}

us_pol_load() { # -> POL_*
	local i f k t pam="" conf=""
	POL_TEXT=() POL_SET=() POL_CUR=() POL_NOW=() POL_FROM=() POL_NOTE=() POL_OFF=() POL_ROOT="" POL_MINAGE=0
	for ((i = 0; i < 4; i++)); do
		f=${POL_FILE[i]} k=${POL_KEY[i]} t=""
		POL_OFF[i]=:: POL_NOTE[i]="" POL_FROM[i]="the default"
		if [[ ! -f $f ]]; then
			POL_OFF[i]=":$k: there is no $f"
		elif ! t=$(cat -- "$f" 2>/dev/null && printf x); then POL_OFF[i]=":$k: $f cannot be read"; fi
		t=${t%x}
		POL_TEXT[i]=$t
		us_pol_val "$t" "$k" && POL_FROM[i]=$f
		[[ $PVAL != never ]] || PVAL=0
		POL_SET[i]=$PVAL POL_NOW[i]=${PVAL:-${POL_DEF[i]}}
		case $i in
		0)
			if [[ -z $PVAL ]]; then
				for f in "$f".d/*.conf; do
					[[ -r $f ]] && us_pol_val "$(<"$f")" "$k" && POL_NOW[0]=$PVAL POL_FROM[0]=$f
				done
			fi
			if ! us_pol_pam pam_pwquality; then
				POL_NOTE[0]="PAM does not use pam_pwquality, so this has no effect yet"
			elif us_pol_arg minlen; then
				POL_NOW[0]=$PVAL POL_FROM[0]="/etc/pam.d/$PARGF"
				POL_NOTE[0]="/etc/pam.d/$PARGF says minlen=$PVAL, which wins: the file has no effect"
			else
				us_pol_arg enforcing || us_pol_val "$t" enforcing
				[[ $PVAL != 0 ]] || POL_NOTE[0]="enforcing = 0: a password that is too short only gets a warning"
			fi
			;;
		1)
			us_pol_val "$t" PASS_MIN_DAYS && [[ $PVAL =~ ^[0-9]{1,5}$ ]] && POL_MINAGE=$((10#$PVAL))
			us_is_bb && POL_OFF[1]=":$k: BusyBox adduser does not read $f"
			;;
		2 | 3)
			if ! us_pol_pam pam_faillock; then
				POL_NOTE[i]="PAM does not use pam_faillock, so this has no effect yet"
			elif us_pol_arg conf && [[ $PVAL != "${POL_FILE[i]}" ]]; then
				POL_NOTE[i]="/etc/pam.d/$PARGF reads $PVAL instead: this file has no effect"
			elif us_pol_arg "$k"; then
				POL_NOW[i]=$PVAL POL_FROM[i]="/etc/pam.d/$PARGF"
				POL_NOTE[i]="/etc/pam.d/$PARGF says $k=$PVAL, which wins: the file has no effect"
			fi
			for k in even_deny_root root_unlock_time; do
				us_pol_val "$t" "$k" && POL_ROOT=$f
				us_pol_arg "$k" && POL_ROOT=/etc/pam.d/$PARGF
			done
			[[ ${POL_NOW[i]} != never ]] || POL_NOW[i]=0
			;;
		esac
		POL_CUR[i]=${POL_SET[i]:-${POL_NOW[i]}}
	done
}

us_pol_row() { # file-text key default meaning : "key value meaning", the last value in the file wins
	local d=""
	us_pol_val "$1" "$2" || PVAL=$3 d=" (default)"
	printf '  %-18s %-10s %s\n' "$2" "$PVAL" "$4$d"
}

us_pol_now() { # index meaning : the same for a value that V can change, with where it comes from
	printf '  %-18s %-10s %s\n' "${POL_KEY[$1]}" "${POL_NOW[$1]}" "$2"
	printf '  %-18s from %s\n' "" "${POL_FROM[$1]}"
	[[ -z ${POL_NOTE[$1]} ]] || printf '  %-18s %s\n' "" "${POL_NOTE[$1]}"
}

us_pol_warn() { # minlen max-days deny unlock-time ("" = not changed) -> PWARN
	local i n c w
	PWARN=()
	for i in 0 1 2 3; do
		n=$((i + 1))
		n=${!n} c=${POL_NOW[i]}
		[[ -n $n && $c =~ ^[0-9]{1,8}$ ]] || continue
		c=$((10#$c)) w=0
		case $i in
		0) ((n < c)) && w=1 ;;
		1) ((n > c)) && w=1 ;;
		2) ((c && n > c)) && w=1 ;;
		3) ((n && (n < c || c == 0))) && w=1 ;;
		esac
		((w)) && PWARN+=("${POL_KEY[i]} $n is weaker than now ($c).")
	done
	if [[ -n $1 ]]; then
		(($1 < 8)) && PWARN+=("Fewer than 8 characters are guessed quickly.")
		(($1 > 20)) && PWARN+=("People cannot choose a password of $1 characters easily: they write it down.")
	fi
	if [[ -n $2 ]]; then
		PWARN+=("PASS_MAX_DAYS is for new accounts only: those that exist keep their own value.")
		(($2 < 99999)) && PWARN+=("An account whose password is too old cannot log in before it is changed, also not with an SSH key. One that has only a key cannot change it: it is locked out.")
		(($2 < 30)) && PWARN+=("Changing every $2 days leads to weak passwords and to people who are locked out.")
	fi
	if [[ -n $3 ]]; then
		if (($3 == 0)); then
			PWARN+=("deny 0 switches the lockout off: passwords can be guessed without end.")
		elif (($3 < 3)); then
			PWARN+=("After $3 wrong tries an account is locked: one typing error can be enough.")
		elif (($3 > 10)); then PWARN+=("$3 tries are many: a lockout after 3 to 10 is usual."); fi
	fi
	if [[ -n $4 ]]; then
		if (($4 == 0)); then
			PWARN+=("unlock_time 0: an account stays locked until root clears it (c). Anybody who knows its name can lock it from outside.")
		elif (($4 < 300)); then
			PWARN+=("$4 seconds hardly slow down somebody who guesses.")
		elif (($4 > 3600)); then PWARN+=("Anybody who knows a name can lock that account for $4 seconds."); fi
	fi
	if [[ -n $3$4 && -n $POL_ROOT ]]; then
		PWARN+=("ROOT CAN BE LOCKED OUT TOO (even_deny_root in $POL_ROOT): wrong passwords from anybody can keep every administrator out. Have another way in, such as a console or a rescue system.")
	fi
	return 0
}

us_pol_diff() { # minlen max-days deny unlock-time as typed -> PD, "" where nothing changes
	local i
	PD=("$1" "$2" "$3" "${4/#never/0}")
	for ((i = 0; i < 4; i++)); do
		if [[ ${POL_OFF[i]} != :: || ! ${PD[i]} =~ ^[0-9]{1,6}$ ]]; then PD[i]=""; else PD[i]=$((10#${PD[i]})); fi
		[[ ${PD[i]} != "${POL_CUR[i]}" ]] || PD[i]=""
	done
}

policy_live() { # form hook: what the values mean
	local w
	FORM_NOTES=()
	us_pol_diff "$p0" "$p1" "$p2" "$p3"
	us_pol_warn "${PD[@]}"
	for ((w = 0; w < 4; w++)); do
		((w == 3)) && [[ ${POL_NOTE[3]} == "${POL_NOTE[2]}" ]] && continue
		[[ ${POL_OFF[w]} != :: || -z ${POL_NOTE[w]} ]] || form_note "${POL_KEY[w]}: ${POL_NOTE[w]}."
	done
	for w in ${PWARN[@]+"${PWARN[@]}"}; do form_note "$w"; done
}

policy_check() { # form check -> PD
	local i v lo=(6 1 0 0) hi=(64 99999 100 604800)
	us_pol_diff "$p0" "$p1" "$p2" "$p3"
	for ((i = 0; i < 4; i++)); do
		[[ ${POL_OFF[i]} == :: ]] || continue
		v="p$i"
		v=${!v}
		[[ $i == 3 && $v == never ]] && v=0
		[[ $v != "${POL_CUR[i]}" ]] || continue
		if [[ ! $v =~ ^[0-9]{1,6}$ ]] || ((10#$v < lo[i] || 10#$v > hi[i])); then
			form_bad "p$i" "${POL_KEY[i]}: a number from ${lo[i]} to ${hi[i]}"
			return 1
		fi
	done
	if [[ -n ${PD[1]} ]] && ((PD[1] < POL_MINAGE)); then
		form_bad p1 "PASS_MIN_DAYS is $POL_MINAGE: nobody could change a password in time"
		return 1
	fi
	if [[ -n ${PD[3]} ]] && ((PD[3] > 0 && PD[3] < 60)); then
		form_bad p3 "60 seconds or more, or 0 = until root clears it"
		return 1
	fi
	[[ -n ${PD[0]}${PD[1]}${PD[2]}${PD[3]} ]] && return 0
	form_bad p0 "nothing is changed yet"
	return 1
}

us_pol_edit() { # key value : the file on stdin with that one value changed, everything else as it was
	# The last line with the key counts, so that one changes. Without one, the
	# new line goes below the commented example, or to the end.
	LC_ALL=C awk -v k="$1" -v v="$2" '
function word(s) { sub(/^[ \t]+/, "", s); sub(/[ \t=\r].*$/, "", s); return k == "minlen" ? tolower(s) : s }
{ l[NR] = $0; if (word($0) == k) at = NR; else { t = $0; if (sub(/^[ \t]*#[ \t]*/, "", t) && word(t) == k) ex = NR } }
END {
	new = k (k ~ /^PASS/ ? "\t" : " = ") v
	for (i = 1; i <= NR; i++) {
		if (i == at) {
			if (match(l[i], /^[ \t]*[^ \t=]+[ \t=]+/)) {
				rest = substr(l[i], RLENGTH + 1)
				sub(/^[^ \t\r#]*/, v, rest)
				l[i] = substr(l[i], 1, RLENGTH) rest
			} else l[i] = new
		}
		print l[i]
		if (!at && i == ex) print new
	}
	if (!at && !ex) print new
}'
}

us_pol_put() { # target new-file text-as-read… pairs of three : write them all, or none when one changed
	local r=0 i
	local -a a=("$@")
	for ((i = 0; i < $#; i += 3)); do
		wf_get "${a[i]}" || return 1
		[[ $WF_OLD == "${a[i + 2]}" ]] && continue
		printf '  %s%s changed since it was read — nothing was written. Start again.%s\n' "$YE" "${a[i]}" "$R"
		cli_done 1
		return 1
	done
	for ((i = 0; i < $#; i += 3)); do
		if ! wf_put "${a[i + 1]}" "${a[i]}"; then
			printf '  %s%s was not written.%s\n' "$RE" "${a[i]}" "$R"
			return 1
		fi
		[[ -z $WF_MADE ]] || printf '  %sbackup: %s%s\n' "$DI" "$WF_MADE" "$R"
	done
}

us_pol_show() { # target new-file text … : what policy_edit would write, and what to know about it
	local i w
	while (($#)); do
		printf '  %s%s%s\n' "$A" "$1" "$R"
		if command -v diff >/dev/null 2>&1; then
			wf_diff "$1" "$2"
		else
			for ((i = 0; i < 4; i++)); do
				[[ ${POL_FILE[i]} != "$1" || -z ${PD[i]} ]] || printf '  %s: %s -> %s\n' "${POL_KEY[i]}" "${POL_CUR[i]}" "${PD[i]}"
			done
			printf '\n'
		fi
		shift 3
	done
	us_pol_warn "${PD[@]}"
	for ((i = 0; i < 4; i++)); do [[ -z ${PD[i]} || -z ${POL_NOTE[i]} ]] || PWARN+=("${POL_KEY[i]}: ${POL_NOTE[i]}."); done
	FORM_NOTES=()
	for w in ${PWARN[@]+"${PWARN[@]}"}; do form_note "! $w"; done
	for w in ${FORM_NOTES[@]+"${FORM_NOTES[@]}"}; do
		strip_to w "$w"
		printf '  %s%s%s\n' "$YE" "$w" "$R"
	done
	printf '\n'
}

policy_edit() { # the form, the diff, the question, the files ; on the page of V
	local p0 p1 p2 p3 i
	local -a PD=() PWARN=() put=()
	us_can_change || {
		term_close "$TOAST" "$YE"
		return
	}
	form_new
	p0=${POL_CUR[0]} p1=${POL_CUR[1]} p2=${POL_CUR[2]} p3=${POL_CUR[3]}
	[[ ${POL_OFF[0]} != :: ]] || form_add p0 "minimum length" text "$p0" "characters, 6 to 64"
	[[ ${POL_OFF[1]} != :: ]] || form_add p1 "maximum age" text "$p1" "days, new accounts only; 99999 = never"
	if [[ ${POL_OFF[2]} == :: ]]; then
		form_add p2 "lock after" text "$p2" "wrong tries, 0 = never"
		form_add p3 "locked for" text "$p3" "seconds, 0 = until root clears it"
	fi
	form_run Continue policy_check policy_live || {
		term_close "nothing changed"
		return
	}
	us_pol_diff "$p0" "$p1" "$p2" "$p3"
	bg_dir || {
		term_close "no temporary folder could be made" "$RE"
		return
	}
	for i in 0 1 2; do
		if ((i < 2)); then
			[[ -n ${PD[i]} ]] || continue
			TMPDIR=$BG_DIR wf_new < <(printf '%s' "${POL_TEXT[i]}" | us_pol_edit "${POL_KEY[i]}" "${PD[i]}")
		else
			[[ -n ${PD[2]}${PD[3]} ]] || continue
			TMPDIR=$BG_DIR wf_new < <(printf '%s' "${POL_TEXT[2]}" |
				if [[ -n ${PD[2]} ]]; then us_pol_edit deny "${PD[2]}"; else cat; fi |
				if [[ -n ${PD[3]} ]]; then us_pol_edit unlock_time "${PD[3]}"; else cat; fi)
		fi || {
			term_close "nothing changed" "$RE"
			return
		}
		put+=("${POL_FILE[i]}" "$TMPF" "${POL_TEXT[i]}")
	done
	us_pol_show "${put[@]}" | act_list
	if ! confirm_yes "  Write this? [y/N] "; then
		us_cancel
	elif us_pol_put "${put[@]}"; then
		term_close "password policy changed — V can undo it" "$GR"
	else term_close "not all was written" "$RE"; fi
}

policy_undo() { # an older copy back, shown first ; on the page of V
	local what n f t l=""
	us_can_change || {
		term_close "$TOAST" "$YE"
		return
	}
	while read -r t n; do l+="${l:+|}$t $n"; done < <(printf '%s\n' "$WF_LIST" | tr '|' '\n' |
		sed 's/^\(.*\.[a-z]*\)\.\([0-9].*\)$/\2 \1/' | LC_ALL=C sort -r)
	form_new
	form_add what "as before" pick "" "the copy made at that time" "$l"
	form_run Continue || {
		term_close "nothing changed"
		return
	}
	if ! command -v diff >/dev/null 2>&1; then
		us_cancel "diff is not installed, so what would change cannot be shown (package diffutils)." "nothing changed"
		return
	fi
	n=${what#* }.${what%% *}
	case $n in
	login.defs.*) f=${POL_FILE[1]} ;;
	pwquality.conf.*) f=${POL_FILE[0]} ;;
	*) f=${POL_FILE[2]} ;;
	esac
	if ! bg_dir || ! wf_get "$f" || ! TMPDIR=$BG_DIR wf_open "$WF_DIR/$n"; then
		term_close "nothing changed" "$RE"
		return
	fi
	t=$WF_OLD
	if cmp -s "$f" "$TMPF"; then
		us_cancel "$f is the same as that copy." "nothing to undo"
		return
	fi
	printf '  %s%s%s\n' "$A" "$f" "$R"
	wf_diff "$f" "$TMPF"
	if ! confirm_yes "  Put this back? [y/N] "; then
		us_cancel
	elif us_pol_put "$f" "$TMPF" "$t"; then
		term_close "$f is back as it was" "$GR"
	else term_close "not written" "$RE"; fi
}

us_view_policy() {
	local t f i n=0
	case $UOS in
	windows)
		printf '$ net accounts\n'
		nt_net accounts 2>&1
		return
		;;
	macos)
		printf '$ pwpolicy -getaccountpolicies\n'
		pwpolicy -getaccountpolicies 2>&1
		return
		;;
	esac
	us_pol_load
	t=${POL_TEXT[1]}
	printf 'New accounts (/etc/login.defs; accounts that exist keep their own values)\n'
	us_pol_now 1 "days until a password must be changed, 99999 = never"
	us_pol_row "$t" PASS_MIN_DAYS "-" "days before it may be changed again"
	us_pol_row "$t" PASS_WARN_AGE "-" "days of warning"
	us_pol_row "$t" ENCRYPT_METHOD "-" "how passwords are kept"
	printf '\nAccounts with another limit\n'
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do
		[[ ${U_MAX[i]} =~ ^[0-9]+$ ]] && ((U_HUMAN[i] && U_MAX[i] < 99999)) || continue
		printf '  %-20s every %s days\n' "${U_NAME[i]}" "${U_MAX[i]}"
		n=1
	done
	((n)) || { if ((SHADOW_OK)); then printf '  none\n'; else printf '  needs root (S)\n'; fi; }
	t=""
	for f in /etc/security/pwquality.conf.d/*.conf /etc/security/pwquality.conf; do [[ -r $f ]] && t+=$(<"$f")$'\n'; done
	printf '\nHow good a new password must be (pwquality)\n'
	if [[ -n $t ]]; then
		us_pol_now 0 "characters (credits below can lower it)"
		us_pol_row "$t" minclass 0 "kinds of characters"
		for f in "dcredit digit" "ucredit capital letter" "lcredit small letter" "ocredit other character"; do
			us_pol_row "$t" "${f%% *}" 0 "-1 = at least one ${f#* }"
		done
		us_pol_row "$t" difok 1 "characters that differ from the old one"
		us_pol_row "$t" enforce_for_root no "also when root sets it"
	else printf '  not installed: pam_unix alone asks for 6 characters or what its minlen= says\n'; fi
	printf '\nLockout after failed logins\n'
	if [[ ${POL_OFF[2]} == :: && $FL_TOOL != pam_tally2 ]]; then
		us_pol_now 2 "wrong tries until an account is locked, 0 = never"
		us_pol_now 3 "seconds it stays locked, 0 = until root clears it (c)"
		[[ -z $POL_ROOT ]] || printf '  %-18s %-10s root can be locked out too (%s)\n' even_deny_root yes "$POL_ROOT"
	elif [[ -n $FL_TOOL ]]; then
		printf '  %s: after %s tries, for %s\n' "$FL_TOOL" "${FL_DENY:-?}" "$(if ((FL_UNL)); then echo "$FL_UNL seconds"; else echo 'good, until reset'; fi)"
	else printf '  none: no pam_faillock or pam_tally2 in /etc/pam.d\n'; fi
	printf '\nPAM lines that set this (they win over the files above)\n'
	n=0
	for f in /etc/pam.d/*; do
		[[ -f $f && -r $f ]] || continue
		while IFS= read -r t; do
			us_trim_to t "${t//[[:space:]]/ }"
			[[ $t != \#* ]] || continue
			[[ $t =~ pam_(pwquality|cracklib|passwdqc|pwhistory|faillock|tally2)\.so || $t =~ ^-?password.*pam_unix\.so ]] || continue
			printf '  %-18s %s\n' "${f##*/}" "$t"
			n=1
		done <"$f"
	done
	((n)) || printf '  none\n'
	printf '\nminlen, PASS_MAX_DAYS, deny and unlock_time can be changed after this page.\nPAM files are never changed here: a wrong line locks everybody out.\n'
}

# --- Who is that address ------------------------------------------------------------
login_whose() { # w on LOGINS : the name and, with a local database, the country of an address
	local a=""
	((SHEET == 3)) && sel_gi && a=${L_FROM[$GI]}
	if [[ $a != *[.:]* ]]; then
		toast "this row has no address" "$YE"
		return
	fi
	term_open "Address — $a"
	page us_view_addr "$a"
	term_close
}

us_view_addr() { # address
	local a=$1 n="" f found=0
	if ! nt_ip4 "$a" && ! nt_ip6 "$a"; then
		printf '%s is a name already.\n' "$a"
		return
	fi
	for f in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 fc00::/7 fe80::/10 ::1/128; do
		nt_in_net "$a" "$f" && printf 'kind     : private (%s), not from the internet\n' "$f" && found=1
	done
	# Asked of the system's resolver, and only now.
	if us_win; then
		n=$(nt_nopc nslookup "$a" 2>/dev/null | awk 'NR > 2 && /^[^ \t].*:/ && !/Address/ { sub(/^[^:]*:[ \t]*/, ""); sub(/\r$/, ""); print; exit }')
	elif command -v getent >/dev/null 2>&1; then
		n=$(getent hosts "$a" 2>/dev/null | awk '{ print $2; exit }')
	else
		n=$(dscacheutil -q host -a ip_address "$a" 2>/dev/null | awk '$1 == "name:" { print $2; exit }')
	fi
	n=${n//[[:cntrl:]]/?}
	printf 'name     : %s\n' "${n:-none (no reverse DNS)}"
	[[ -n $n ]] && printf '           (the owner of the address chose it: it proves nothing)\n'
	((found)) && return 0
	n=""
	if command -v mmdblookup >/dev/null 2>&1; then
		for f in /usr/share/GeoIP /var/lib/GeoIP /usr/local/share/GeoIP /opt/homebrew/var/GeoIP; do
			for f in "$f"/*Country*.mmdb "$f"/*City*.mmdb; do
				[[ -r $f && -z $n ]] || continue
				n=$(mmdblookup --file "$f" --ip "$a" country names en 2>/dev/null | us_mmdb_text)
				[[ -n $n ]] && n+=" (${f##*/})"
			done
		done
	fi
	if [[ -z $n ]] && command -v geoiplookup >/dev/null 2>&1; then
		f=geoiplookup
		[[ $a == *:* ]] && f=geoiplookup6
		n=$("$f" "$a" 2>/dev/null | awk -F': ' '/Country/ && !/not found/ { print $2; exit }')
	fi
	n=${n//[[:cntrl:]]/?}
	printf 'country  : %s\n' "${n:-not known (needs a local database: mmdblookup with GeoLite2-Country.mmdb, or geoiplookup)}"
}

us_mmdb_text() { awk -F'"' 'NF > 2 { print $2; exit }'; } # mmdblookup's answer on stdin: "Germany" <utf8_string>

# --- Sudo use -------------------------------------------------------------------------
sudo_use() { # H on SUDO : who ran what, from the log
	if us_win; then
		toast "no sudo on Windows" "$YE"
		return
	fi
	term_open "Sudo use"
	page us_view_sudo_use
	term_close
}

us_view_sudo_use() {
	printf 'From %s. Programs are counted without their arguments, which may hold secrets; L shows the log itself.\n' "${AUTHSRC:-no log}"
	case $AUTHSRC in
	"") return 0 ;;
	journal) as_root journalctl -q --no-pager -o short _COMM=sudo 2>/dev/null ;;
	unified) as_root log show --last 1d --style syslog --predicate 'process == "sudo"' 2>/dev/null ;;
	*) r_root "$AUTHSRC" cat -- "$AUTHSRC" 2>/dev/null ;;
	esac | us_sudo_parse
}

us_sudo_parse() { # auth log on stdin -> the tables
	LC_ALL=C awk '
/sudo(\[[0-9]+\])?: / && / ; USER=| ; COMMAND=/ {
	when = $1 " " $2 " " $3
	if ($1 ~ /^[0-9][0-9][0-9][0-9]-/) when = substr($1, 1, 19)
	s = $0; sub(/^.*sudo(\[[0-9]+\])?: +/, "", s)
	i = index(s, " : "); if (!i) next
	who = substr(s, 1, i - 1); s = substr(s, i + 3)
	as = s; if (sub(/^.* ; USER=/, "", as)) sub(/ .*/, "", as); else as = "root"
	cmd = s; if (!sub(/^.* ; COMMAND=/, "", cmd)) cmd = "-"
	sub(/ .*/, "", cmd)
	if (s !~ /^(TTY|PWD|USER|GROUP|HOST|TSID|COMMAND)=/) { why = s; sub(/ ; .*/, "", why); k = who "\t" why; bad[k]++; blast[k] = when; nb++; next }
	k = who "\t" as "\t" cmd; n[k]++; last[k] = when; all++
}
END {
	if (nb) {
		printf "\nREFUSED\n  %-16s %6s  %-20s %s\n", "WHO", "TIMES", "LAST", "WHY"
		for (k in bad) { split(k, a, "\t"); printf "  %-16s %6d  %-20s %s\n", a[1], bad[k], blast[k], a[2] }
	}
	if (!all) { print "\nno sudo command is in this log"; exit }
	printf "\nRAN\n  %-16s %6s  %-20s %-10s %s\n", "WHO", "TIMES", "LAST", "AS", "PROGRAM"
	for (;;) { # most used first
		m = 0
		for (k in n) if (n[k] > m || (n[k] == m && m && k < b)) { m = n[k]; b = k }
		if (!m) break
		split(b, a, "\t"); printf "  %-16s %6d  %-20s %-10s %s\n", a[1], m, last[b], a[2], a[3]
		delete n[b]
	}
}'
}

# --- Many accounts from a file ------------------------------------------------------------
# name|groups|public key, one account per line; "#" starts a comment line.
us_import_read() { # file -> IM_N IM_G IM_K IM_BAD (why a line is left out), all checked
	local line n g k x bad ln=0 seen=" " c
	IM_N=() IM_G=() IM_K=() IM_BAD=()
	c=$(<"$1") || return 1
	while IFS= read -r line; do
		ln=$((ln + 1))
		line=${line%$'\r'}
		[[ -n ${line//[[:space:]]/} && $line != \#* ]] || continue
		bad="" g="" k=""
		n=${line%%|*}
		us_trim_to n "$n"
		if [[ $line == *'|'* ]]; then
			g=${line#*|}
			[[ $g == *'|'* ]] && k=${g#*|}
			g=${g%%|*}
		fi
		us_trim_to k "$k"
		x="" # the groups, one blank between them
		for g in ${g//,/ }; do
			if us_gidx "$g"; then x+="${x:+ }$g"; else bad="a group in the second field does not exist"; fi
		done
		if [[ $line == *[[:cntrl:]]* ]]; then
			bad="control characters"
		elif ! us_name_ok "$n"; then
			bad="name: $NW"
		elif us_uidx "$n"; then
			bad="exists already"
		elif us_in "$n" "$seen"; then
			bad="twice in this file"
		elif [[ $k == *'|'* ]]; then
			bad="more than three fields (a password does not belong in this file)"
		elif [[ -n $k ]]; then
			if ! sk_ktype "${k%% *}"; then
				bad="the third field is not a public key"
			elif us_key_parse "$k"; then
				k=$KLINE
			else bad=$KERR; fi
		fi
		seen+="$n "
		ctl_clean n "$n"
		IM_N+=("${n:-line $ln}") IM_G+=("$x") IM_K+=("$k") IM_BAD+=("$bad")
	done <<<"$c"
	return 0
}

us_import_list() { # the table: what each line becomes, or became (IM_RES)
	local i g t
	printf '    %-20s %-26s %-10s %s\n' ACCOUNT GROUPS KEY "$1"
	for ((i = 0; i < ${#IM_N[@]}; i++)); do
		t=${IM_RES[i]:-}
		if [[ -n ${IM_BAD[i]} ]]; then
			t="left out: ${IM_BAD[i]}"
		elif [[ -z $t ]]; then
			t=new
			for g in ${IM_G[i]}; do us_gidx "$g" && [[ -n ${G_SUDO[GX]} ]] && t="new · an administrator ($g)"; done
			[[ -n ${IM_K[i]} ]] || t+=" · no key: cannot log in yet"
		fi
		g=-
		# A line that is left out may hold a password in the wrong place.
		[[ -n ${IM_K[i]} ]] && g=${IM_K[i]%% *} g=${g#ssh-} g=${g#ecdsa-sha2-}
		[[ -n ${IM_BAD[i]} ]] && g=-
		printf '    %-20s %-26s %-10s %s\n' "${IM_N[i]}" "${IM_G[i]:--}" "${g:0:10}" "$t"
	done
}

user_import() { # I : accounts from a file ; [file]
	local f=${1:-} i n=0 bad=0 sh=/bin/sh fail=0
	if [[ $UOS != linux ]]; then
		toast "accounts are created from a file on Linux only" "$YE"
		return
	fi
	us_can_change || return
	term_open "New accounts from a file"
	if [[ -z $f ]]; then
		printf '  %sOne account per line: name|group group|public key. No passwords.%s\n\n' "$DI" "$R"
		pick_file f "$PWD" || {
			us_cancel "no file chosen."
			return
		}
	fi
	if [[ ! -f $f || ! -r $f ]] || ! us_import_read "$f"; then
		cli_done 1
		us_cancel "$f cannot be read." "the file cannot be read"
		return
	fi
	IM_RES=()
	for ((i = 0; i < ${#IM_N[@]}; i++)); do if [[ -n ${IM_BAD[i]} ]]; then bad=$((bad + 1)); else n=$((n + 1)); fi; done
	us_import_list "WHAT HAPPENS" | act_list
	printf '\n'
	if ((n == 0)); then
		cli_done 1
		us_cancel "No line can be used." "nothing to create"
		return
	fi
	us_keyword "$n" account
	printf '  %sThey get no password: their key logs them in, sudo by group asks for a password they do not have yet (P).%s\n' "$DI" "$R"
	((bad)) && printf '  %s%s line(s) are left out, see above.%s\n' "$YE" "$bad" "$R"
	confirm_yes "  Create $KW? [y/N] " || {
		us_cancel
		return
	}
	[[ -x /bin/bash ]] && sh=/bin/bash
	for ((i = 0; i < ${#IM_N[@]}; i++)); do
		IM_RES[i]=""
		[[ -z ${IM_BAD[i]} ]] || continue
		if ! us_make "${IM_N[i]}" "" "$sh" "/home/${IM_N[i]}" "${IM_G[i]}" "key only"; then
			IM_RES[i]="NOT created" fail=$((fail + 1))
		elif [[ -n $GATE ]]; then
			IM_RES[i]="dry run"
		elif ((MK_BAD)); then
			IM_RES[i]="created, but a group or its password state failed" fail=$((fail + 1))
		elif [[ -z ${IM_K[i]} ]]; then
			IM_RES[i]="created, no key"
		elif us_ak_add "${IM_N[i]}" "${IM_K[i]}"; then
			IM_RES[i]="created with its key"
		else IM_RES[i]="created, its key could NOT be written" fail=$((fail + 1)); fi
	done
	printf '\n'
	us_import_list RESULT
	if ((fail)); then
		cli_done 1
		term_close "$fail of $n accounts have a problem — see the table" "$RE"
	else term_close "$n account(s) created" "$GR"; fi
}

# --- A leaver, step by step ------------------------------------------------------------------
us_sig() { run_shown as_root kill -s "$@"; } # SIGNAL pid… (lib/procs.sh pk_escalate)

us_arch_dir() { # folder : made for root alone, 1 = it cannot be trusted
	[[ $GATE == ro ]] && return 1
	SHOWN_AS="mkdir -p $1 (for root only)"
	# shellcheck disable=SC2016
	run_shown as_root sh -c 'umask 077
mkdir -p "$1" || exit 1
p=$(cd "$1" && pwd -P) || exit 1
while :; do
	l=$(ls -ldn "$p"); m=${l%% *}; u=$(printf "%s\n" "$l" | awk "{ print \$3 }")
	case $m in ?????w*|????????w*) u=x ;; esac
	if [ "$u" != 0 ]; then echo "$p can be changed by others than root: choose another folder" >&2; exit 1; fi
	[ "$p" = / ] && exit 0
	p=${p%/*}; [ -n "$p" ] || p=/
done' sh "$1"
}

us_archive() { # home file : tar it and compare the archive with the folder -> 0 made and verified
	local h=$1 f=$2 a b
	SHOWN_AS="${SUDO:+sudo }tar -czf $f -C ${h%/*} ./${h##*/}"
	# shellcheck disable=SC2016
	run_shown as_root sh -c 'umask 077; set -C; : >"$1.part" || exit 1; set +C; tar -czf "$1.part" -C "$2" "./$3"' sh "$f" "${h%/*}/" "${h##*/}" || {
		[[ -n $GATE ]] || as_root rm -f -- "$f.part"
		printf '  %sThe archive was not made.%s\n' "$RE" "$R"
		return 1
	}
	[[ -n $GATE ]] && return 0
	printf '  comparing the archive with the folder…\n'
	# shellcheck disable=SC2016
	a=$(as_root sh -c 'gzip -t "$1.part" && tar -tzf "$1.part" | wc -l' sh "$f" 2>/dev/null)
	# shellcheck disable=SC2016
	b=$(as_root sh -c 'find "$1" ! -type s -print0 | tr -dc "\000" | wc -c' sh "$h" 2>/dev/null)
	a=${a//[!0-9]/} b=${b//[!0-9]/}
	if [[ -z $a || $a != "$b" ]]; then
		printf '  %sNot verified: %s entries in the archive, %s in the folder.%s\n' "$RE" "${a:-0}" "${b:-?}" "$R"
		as_root rm -f -- "$f.part"
		return 1
	fi
	# GNU tar compares the contents too.
	# shellcheck disable=SC2016
	if ! as_root sh -c 'case $(tar --version 2>/dev/null) in *GNU*) tar -dzf "$1.part" -C "$2" ;; esac' sh "$f" "${h%/*}/"; then
		printf '  %sNot verified: a file differs from the archive (still in use?).%s\n' "$RE" "$R"
		as_root rm -f -- "$f.part"
		return 1
	fi
	run_shown as_root mv -- "$f.part" "$f" || return 1
	printf '  %sverified: %s entries%s\n' "$GR" "$a" "$R"
}

user_offboard() { # X : lock, log out, archive, take keys and crontab, list what is left ; every step asks
	us_edit_user || return
	local u=$SU i=$UI h j k n p="" f ok=0 dir stamp did=0 tab twin="" SN need free
	h=${U_HOME[$i]%/}
	if [[ $UOS != linux ]]; then
		toast "this works on Linux only; t and d do it by hand" "$YE"
		return
	fi
	if ! us_guard "$u" delete; then
		toast "$u: $GW" "$RE"
		return
	fi
	us_can_change || return
	for ((j = 0; j < ${#U_NAME[@]}; j++)); do [[ $j != "$i" && ${U_UID[j]} == "${U_UID[$i]}" ]] && twin=${U_NAME[j]}; done
	term_open "Offboard — $u"
	printf '  Six steps, each asks by itself. The account stays; d deletes it later.\n'
	printf '  account : %s · %s\n  home    : %s\n  sudo    : %s\n\n' "$u" "${U_STATE[$i]}" "${h:--}" "${U_SUDO[$i]:-no}"

	printf '  %s1. Lock the password and expire the account%s\n' "$A" "$R"
	if [[ ${U_STATE[$i]} == expired ]]; then
		printf '     done already\n\n'
	elif confirm_yes "  Lock $u? [y/N] "; then
		did=1
		if us_is_bb; then
			us_x passwd -l "$u"
			printf '  %sBusyBox cannot expire an account: step 5 takes its keys.%s\n\n' "$YE" "$R"
		else us_x usermod -L -e 1 "$u"; fi
	fi

	printf '  %s2. End its sessions and programs%s\n' "$A" "$R"
	n=0
	for ((j = 0; j < ${#S_USER[@]}; j++)); do
		[[ ${S_USER[j]} == "$u" ]] || continue
		n=1
		us_ses_name "$j"
		if ((S_MINE[j])); then
			printf '  %s%s: this tool runs in it — left alone%s\n' "$YE" "$SN" "$R"
		elif confirm_yes "  End the session of $SN? [y/N] "; then
			did=1
			us_ses_stop "$u" "${S_TTY[j]}" "${S_ID[j]}" || printf '  %snot ended%s\n' "$YE" "$R"
		fi
	done
	if [[ -n $twin ]]; then
		printf '  %s%s has the same uid: their programs and files cannot be told apart.%s\n' "$YE" "$twin" "$R"
	else
		us_user_pids "$u"
		if [[ -n $UPIDS ]]; then
			n=1
			printf '  still running: %s\n' "$UNAMES"
			if confirm_yes "  End these programs? [y/N] "; then
				did=1
				pk_escalate us_sig "$UPIDS"
			fi
		fi
	fi
	((n)) || printf '     none\n'
	printf '\n'

	printf '  %s3. Archive the home folder%s\n' "$A" "$R"
	stamp=$(date +%Y%m%d-%H%M%S)
	dir=""
	if [[ -z $h ]] || ! as_root test -d "$h"; then
		printf '     there is no home folder\n\n'
		((ok == 0)) && ok=1
	elif [[ $h != /*/* || $h == *..* ]] || as_root test -L "$h"; then
		printf '  %s%s is not an ordinary home folder: not archived here.%s\n\n' "$YE" "$h" "$R"
	elif confirm_yes "  Archive $h? [y/N] "; then
		did=1
		ask_opt dir "  into the folder  " /var/backups/users
		need=$(as_root du -skx "$h" 2>/dev/null)
		need=${need%%[!0-9]*}
		ut_free "$dir"
		free=$BFREE
		if [[ $dir != /?* || $dir/ == "$h"/* ]]; then
			printf '  %sThat must be a full path outside %s.%s\n' "$RE" "$h" "$R"
		elif [[ -n $need && -n $free ]] && ((free < need)); then
			kb_human "$need"
			printf '  %sNot enough room there: the folder has %s.%s\n' "$RE" "$KBH" "$R"
		elif us_arch_dir "$dir"; then
			f="$dir/$u-$stamp.tar.gz"
			us_archive "$h" "$f" && ok=2
		fi
		printf '\n'
	fi

	printf '  %s4. Its crontab%s\n' "$A" "$R"
	tab=$(as_root crontab -u "$u" -l 2>/dev/null)
	if ! command -v crontab >/dev/null 2>&1 || [[ -z $tab ]]; then
		printf '     none\n\n'
	elif ((ok < 1)); then
		printf '  %skept: nothing is removed without a verified archive of the home folder%s\n\n' "$YE" "$R"
	else
		printf '%s\n' "$tab" | LC_ALL=C tr -d '\000-\010\013-\037\177' | sed 's/^/    /' | act_list
		[[ -n $dir ]] || dir=/var/backups/users
		if confirm_yes "  Remove it (a copy goes to $dir)? [y/N] "; then
			did=1
			f="$dir/$u-$stamp.crontab"
			# shellcheck disable=SC2016
			if us_arch_dir "$dir" && SHOWN_AS="crontab -u $u -l > $f" &&
				run_shown as_root sh -c 'umask 077; set -C; crontab -u "$1" -l >"$2" && [ -s "$2" ]' sh "$u" "$f"; then
				us_x crontab -u "$u" -r
			else printf '  %snot copied, so not removed%s\n' "$RE" "$R"; fi
		fi
		printf '\n'
	fi

	printf '  %s5. Its SSH keys%s\n' "$A" "$R"
	n=0 k=""
	for ((j = 0; j < ${#K_USER[@]}; j++)); do
		[[ ${K_USER[j]} == "$u" ]] || continue
		n=$((n + 1))
		[[ $k == *$'\n'"${K_FILE[j]}"$'\n'* ]] || k+=$'\n'"${K_FILE[j]}"$'\n'
	done
	if ((n == 0)); then
		printf '     none found\n\n'
	elif ((ok < 1)); then
		printf '  %skept: nothing is removed without a verified archive of the home folder%s\n\n' "$YE" "$R"
	else
		us_keyword "$n" key
		if confirm_yes "  Take $KW out of its authorized_keys (a backup stays beside it)? [y/N] "; then
			did=1
			while IFS= read -r f; do
				[[ -n $f ]] || continue
				AKL=() AK_SUM=any
				us_ak_write "$u" "$f" || [[ -n $GATE ]] || printf '  %s%s was not written%s\n' "$RE" "$f" "$R"
			done <<<"$k"
		fi
		printf '\n'
	fi

	printf '  %s6. What it owns outside its home folder%s\n' "$A" "$R"
	if [[ -n $twin ]]; then
		printf '     not told apart from %s\n' "$twin"
	else
		GATE_READ=1
		if confirm_yes "  Search the local disks for its files? [y/N] "; then
			GATE_READ=0
			page us_view_owned "$u" "$h"
		fi
		GATE_READ=0
	fi
	[[ -n ${U_SUDO[$i]} ]] && printf '\n  %sIt still has sudo (%s): A revokes it.%s\n' "$YE" "${U_SUDO[$i]}" "$R"
	if ((did)); then term_close "$u: done as shown — d deletes the account" "$GR"; else term_close "$u: nothing changed"; fi
}

us_user_pids() { # user -> UPIDS UNAMES, its processes ; none when one of them carries this tool
	local p c
	UPIDS="" UNAMES=""
	us_procs
	us_mine ""
	while read -r p; do
		p=${p##*/}
		[[ $p =~ ^[0-9]+$ ]] && ((p > 1)) || continue
		if us_in "$p" "$MY_PID"; then
			printf '  %sThis tool was started through its programs: they are left alone.%s\n' "$YE" "$R"
			UPIDS=""
			return 0
		fi
		c=""
		{ read -r c; } 2>/dev/null <"/proc/$p/comm"
		ctl_clean c "$c"
		UPIDS+="$p " UNAMES+="${UNAMES:+, }$c ($p)"
	done < <(find /proc -maxdepth 1 -user "$1" -name '[0-9]*' 2>/dev/null)
	UPIDS=${UPIDS% }
}

us_view_owned() { # user home : its files on the local disks, without the home folder
	local m
	local -a at=(/)
	while IFS= read -r m; do [[ $m == /?* && -d $m && $m != /boot* ]] && at+=("$m"); done < <(df -P 2>/dev/null | awk '$1 ~ /^\/dev\// && $6 != "/" { print $6 }')
	printf 'Files of %s outside %s (on %s)\n\n' "$1" "${2:-its home}" "${at[*]}"
	as_root find "${at[@]}" -xdev \( -path "${2:-/nonexistent}" -o -path /proc -o -path /sys \) -prune -o -user "$1" -print 2>/dev/null |
		LC_ALL=C sort -u | LC_ALL=C awk '{ gsub(/[[:cntrl:]]/, "?"); print } END { printf "\n%d found\n", NR }'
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
	local v=""
	[[ $np == y ]] && v="NOPASSWD: "
	FORM_NOTES=()
	if [[ -n $alias ]]; then
		form_note "Cmnd_Alias $alias = $cmds"
		form_note "$who ALL=($runas) $v$alias"
	else form_note "$who ALL=($runas) $v$cmds"; fi
	us_cmd_risk "$cmds"
	for v in ${RISK[@]+"${RISK[@]}"}; do form_note "! $v"; done
	return 0
}

sudo_new_check() {
	local k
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
	if [[ -n $alias ]]; then
		if [[ ! $alias =~ ^[A-Z][A-Z0-9_]*$ || $alias == ALL ]]; then
			form_bad alias "capital letters, digits and _, starting with a letter"
			return 1
		elif [[ $cmds == ALL ]]; then
			form_bad alias "a name is for a list of commands, not for ALL"
			return 1
		fi
		for ((k = 0; k < ${#R_KIND[@]}; k++)); do
			[[ ${R_KIND[k]} == alias && ${R_TEXT[k]} =~ [[:space:]]$alias[[:space:]]*= ]] || continue
			form_bad alias "$alias exists already (${R_FILE[k]##*/}:${R_LINE[k]})"
			return 1
		done
	fi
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
	local who cmds runas np name rule SW alias v
	term_open "New sudo rule"
	form_new
	form_add who for text "" "an account, or %group"
	form_add cmds commands text ALL "ALL, or absolute paths separated by commas; with arguments: only those"
	form_add alias "name for them" text "" "optional, like WEB_RESTART: a Cmnd_Alias"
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
	[[ -n $alias ]] && rule="Cmnd_Alias $alias = $cmds"$'\n'"$who ALL=($runas) $np$alias"
	us_cmd_risk "$cmds"
	if ((${#RISK[@]})); then
		printf '  %sThis gives more than it says:%s\n' "$YE" "$R"
		for v in "${RISK[@]}"; do
			ctl_clean v "$v"
			printf '    %s%s%s\n' "$YE" "$v" "$R"
		done
		confirm_yes "  Go on all the same? [y/N] " || {
			us_cancel "nothing installed." "rule not installed"
			return
		}
	fi
	us_sudo_install "$name" "$rule" || {
		term_close "rule not installed" "$RE"
		return
	}
	if ((HAS_SUDO)) && [[ $who != %* && -z $GATE ]]; then run_read as_root sudo -l -U "$who"; fi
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
	5) session_view ;;
	6) review_go ;;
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
	c:0) user_unlock_fails ;;
	X:0) user_offboard ;;
	I:0) user_import ;;
	M:0) homes_measure ;;
	V:0) policy_view ;;
	w:3) login_whose ;;
	H:4) sudo_use ;;
	K:5) session_end ;;
	m:5) session_message ;;
	v:5) session_view ;;
	v:6) review_view ;;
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
	KEY:[iedtnvAKPWEcXIMVwHm]) do_key "${EV#KEY:}" ;;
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

cli_verb() { # lock|unlock|clear-fails user, end-session tty|id, import file : (act_cli, lib/tui.sh)
	local v=$1 n=$2 i gi=-1 st
	us_os
	scan_apply <<EOF
$(scan_job)
EOF
	case $v in
	import)
		user_import "$n"
		return
		;;
	end-session)
		for ((i = 0; i < ${#S_USER[@]}; i++)); do [[ $n == "${S_TTY[$i]}" || $n == "${S_ID[$i]}" ]] && gi=$i && break; done
		SHEET=5
		build_list
		if ((gi < 0)) || ! cli_sel "$gi"; then
			cli_bad "no session \"$n\" (see --list)"
		elif ((S_MINE[gi])); then
			cli_bad "this tool runs in that session, or may"
		else session_end; fi
		return
		;;
	esac
	for ((i = 0; i < ${#U_NAME[@]}; i++)); do [[ $n == "${U_NAME[$i]}" ]] && gi=$i && break; done
	SHEET=0 SHOW_SYS=1
	build_list
	us_pre || return
	if ((gi < 0)) || ! cli_sel "$gi"; then
		cli_bad "no account named \"$n\" (see --list)"
		return
	fi
	us_edit_user || {
		cli_bad "$n is kept by the directory"
		return
	}
	if [[ $v == clear-fails ]]; then
		user_unlock_fails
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
		us_fail_text "$i"
		((FLK)) && ck_add warn "$n" "$FLT"
	done
	for ((i = 0; i < ${#V_KIND[@]}; i++)); do
		# An admin nobody uses, and a second root; the other findings are for a reader.
		case ${V_KIND[i]}:${V_CODE[i]} in
		"uid 0":* | unused:y | "never in":y) ck_add warn "${V_WHO[i]}" "an administrator: ${V_TEXT[i]}" ;;
		esac
	done
	ck_end
}

us_ll_iso() { # user index : YYYY-MM-DD, "never" or nothing
	case ${U_LL[$1]} in
	"") ;;
	0) echo never ;;
	*) dt_to_iso "${U_LL[$1]}" && echo "$DT" ;;
	esac
}

print_json() { # --list --json : the plain tables as JSON, nothing cut
	local i n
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
			keys# "${U_KEYS[$i]}" sudo "${U_SUDO[$i]}" groups "${U_GROUPS[$i]}" last_login "$(us_ll_iso "$i")" \
			directory "${U_DIR[$i]}" second_factor "${U_2FA[$i]}" failed_tries# "${U_FC[$i]}" locked_out? "$(us_fail_text "$i" && echo "$FLK")"
	done
	js_table sessions
	for ((i = 0; i < ${#S_USER[@]}; i++)); do
		js_row user "${S_USER[$i]}" terminal "${S_TTY[$i]}" from "${S_FROM[$i]}" since "${S_WHEN[$i]}" idle "${S_IDLE[$i]}" \
			id "${S_ID[$i]}" own? "$((S_MINE[i] ? 1 : 0))"
	done
	js_table review
	for ((i = 0; i < ${#V_KIND[@]}; i++)); do
		case ${V_CODE[$i]} in r) n=crit ;; y) n=warn ;; *) n=info ;; esac
		js_row account "${V_WHO[$i]}" finding "${V_KIND[$i]}" level "$n" text "${V_TEXT[$i]}"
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

	if ((${#S_USER[@]})); then
		printf '\n  SESSIONS (%s)\n' "${#S_USER[@]}"
		printf '  %-20s %-10s %-8s %-18s %s\n' USER TERMINAL IDLE SINCE FROM
		for ((i = 0; i < ${#S_USER[@]}; i++)); do
			us_cut nm "${S_USER[$i]}" 20
			printf '  %-20s %-10s %-8s %-18s %s\n' "$nm" "${S_TTY[$i]:--}" "${S_IDLE[$i]:--}" "${S_WHEN[$i]:--}" "${S_FROM[$i]:-local}"
		done
	fi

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
	printf '\n'
	us_report | sed 's/^./  &/'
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
	# who(1) needs the terminal, which the scan in the background does not have.
	declare -F nt_ssh_session >/dev/null && ! us_win && nt_ssh_session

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
