#!/usr/bin/env bash
# ============================================================================
#  SECURITY  (part of CLI TOOLBOX; shows the toolbox release version)
#  Hardening score, bans, sshd settings, SELinux / AppArmor, risky files, audit
#  Keys   ↑↓ / j k  move     ←→ / Tab / 1-6  sheet     Enter / o  open
#         x fix this one finding   e edit an sshd value   d take back / unban
#         i ban an address, allow one, new jail   t jail or profile on / off
#         R file scan, AIDE, rkhunter, chkrootkit   A accept the SUID files
#         T test sshd and fail2ban settings   L ban log, audit log
#         U restore a backup   v raw output   O the tool that owns the row
#         r rescan   / find   ? help   s settings
#         q quit (toolbox: q / b back, Q / Ctrl-C quit all)
#  Mouse  click tab/row · click again = Enter · wheel = scroll
#  Flags  -l / --list [--json]  every sheet as text
#         --check [NAME]…   score, sshd, jails, suid, aide, mac; exit 0-3
#         -h / --help  this
#  Env    SEC_SCORE_MIN=60 (%)  SEC_MAC_WARN=50 (denials in an hour)  SEC_SCAN_DAYS=30
#         SEC_ROLLBACK=60 (seconds to keep a changed sshd setting)
#  Needs  root (or sudo) for most of it and for changes; changes: Linux only
#  Config backups/, state/ next to this script
# ============================================================================

[[ -n "${BASH_VERSION:-}" ]] || {
	echo "Security needs bash."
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
STATE_DIR=${SEC_STATE:-"${SCRIPT_DIR}/state"}
FX=${SEC_FIXTURES:-}
SR=${FX:+$FX/root} # in front of /proc, /sys and /etc: saved copies of them
TMO=${SEC_TMO:-20}
[[ $TMO =~ ^[1-9][0-9]{0,3}$ ]] || TMO=20

TUI_LIB="${SCRIPT_DIR}/../../lib/tui.sh"
# shellcheck source=../../lib/tui.sh
[[ -r $TUI_LIB ]] && . "$TUI_LIB"
LIBS="util check net files rows undo sshkeys"
for _l in $LIBS; do
	# shellcheck disable=SC1090
	[[ -r ${TUI_LIB%/*}/$_l.sh ]] && . "${TUI_LIB%/*}/$_l.sh"
done
TOOLBOX_VERSION=dev
[[ -n ${_TUI_LIB_LOADED:-} ]] && resolve_version "$ROOT_DIR"

NUM() { if [[ ${!1:-} =~ ^[0-9]{1,6}$ ]]; then printf -v "$1" '%s' "$((10#${!1}))"; else printf -v "$1" '%s' "$2"; fi; }
NUM SEC_SCORE_MIN 60
NUM SEC_MAC_WARN 50
NUM SEC_SCAN_DAYS 30
NUM SEC_ROLLBACK 60
((SEC_ROLLBACK >= 10 && SEC_ROLLBACK <= 900)) || SEC_ROLLBACK=60
# shellcheck disable=SC2034
WF_DIR=${SEC_BACKUPS:-"${SCRIPT_DIR}/backups"} # lib/files.sh
# shellcheck disable=SC2034
UN_DIR=$STATE_DIR UN_SECS=$SEC_ROLLBACK UN_WHAT="sshd settings" UN_KEEP="toolbox security keep" # lib/undo.sh

# What this tool writes, all of it:
SSHD_FILE=/etc/ssh/sshd_config.d/00-toolbox.conf # read first: the first value wins
JAIL_FILE=/etc/fail2ban/jail.d/90-toolbox.local # read last, so it wins

# --- State ------------------------------------------------------------------
SHEETS=6
SHEET=0
SEL_MEM=(0 0 0 0 0 0)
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
TUI_NAME="Security"
SUBTITLE="hardening, bans, sshd, confinement and risky files"
SHEET_FULL=(SCORE BANS SSHD MAC FILES AUDIT)
SHEET_ABBR=(SCO BAN SSH MAC FIL AUD)
SHEET_COUNTED=(0 0 0 0 0 0)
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
JOB="" # scan | files
BUSY_MSG=""
SCAN_MSG=""
CNT=(0 0 0 0 0 0)
FACTS="score unsure root bad jails f2b"
for _l in $FACTS; do printf -v "F_$_l" '%s' ""; done
NOW0=0 # epoch when SECONDS was 0
if [[ -n ${EPOCHSECONDS:-} ]]; then NOW0=$((EPOCHSECONDS - SECONDS)); else NOW0=$(($(date +%s) - SECONDS)); fi
OSK=linux
case $OSTYPE in darwin*) OSK=macos ;; msys* | cygwin*) OSK=windows ;; linux*) ;; *) OSK=other ;; esac
[[ -n $FX && -r $FX/os ]] && read -r OSK <"$FX/os"
[[ $OSK == linux ]] && PATH=$PATH:/usr/sbin:/sbin # sshd and the rest; cron and su leave them out
SSHD_CONF=/etc/ssh/sshd_config
[[ -e $SR$SSHD_CONF || ! -e $SR/usr/etc/ssh/sshd_config ]] || SSHD_CONF=/usr/etc/ssh/sshd_config # openSUSE

# The sshd baseline: name|rule|good value|weight|why. in = one of; le = at most;
# not = none of these words in the list (the good value takes them out); is = shown only.
SSHD_BASE='permitrootlogin|in|prohibit-password no without-password forced-commands-only|3|root with a password is what every bot tries first
passwordauthentication|in|no|2|passwords can be guessed, keys cannot
kbdinteractiveauthentication|in|no|2|PAM asks for the password here too, unless it is used for a second factor
permitemptypasswords|in|no|3|an account without a password would be open
pubkeyauthentication|in|yes|1|keys are the safe way in
hostbasedauthentication|in|no|2|trusts another machine to say who somebody is
ignorerhosts|in|yes|1|.rhosts files let users open doors for others
strictmodes|in|yes|2|refuses key files that others can write
permituserenvironment|in|no|1|lets a user load code into the login (LD_PRELOAD)
x11forwarding|in|no|1|a server needs no graphics; it opens a way back to your desktop
maxauthtries|le|6|1|tries per connection
logingracetime|le|120|1|seconds an unknown connection may stay open
ciphers|not|*-cbc,3des*,arcfour*,blowfish*,cast128*|2|old ciphers that can be broken
macs|not|hmac-md5*,hmac-sha1*,umac-64*,hmac-ripemd160*|1|old checksums
kexalgorithms|not|diffie-hellman-group1-*,diffie-hellman-group14-sha1,diffie-hellman-group-exchange-sha1|2|old key exchanges
allowtcpforwarding|is||0|tunnels through this machine; no is stricter
allowagentforwarding|is||0|the agent of a user can be used by root here
clientaliveinterval|is||0|seconds after which a silent client is asked; 0 = never
port|is||0|another port keeps the log quiet, not the server safe
allowusers|is||0|when set, only these may log in
allowgroups|is||0|when set, only members may log in
usepam|is||0|account and session rules of PAM'

# Kernel values that make an attack harder: name|good (first = the one to set)|weight|why
KERN_BASE='kernel.randomize_va_space|2|2|address randomisation
kernel.kptr_restrict|1 2|1|hides kernel addresses
kernel.dmesg_restrict|1|1|keeps the kernel log from normal users
kernel.yama.ptrace_scope|1 2 3|1|a program cannot read the memory of others
kernel.unprivileged_bpf_disabled|1 2|1|a long line of kernel holes starts there
fs.protected_hardlinks|1|1|stops a class of tricks in /tmp
fs.protected_symlinks|1|1|stops a class of tricks in /tmp
fs.suid_dumpable|0 2|2|memory of privileged programs does not land in readable files
net.ipv4.tcp_syncookies|1|1|answers during a SYN flood
net.ipv4.conf.all.accept_redirects|0|1|a stranger should not change the routes
net.ipv6.conf.all.accept_redirects|0|1|a stranger should not change the routes
net.ipv4.conf.all.accept_source_route|0|1|the sender should not pick the way
net.ipv4.icmp_echo_ignore_broadcasts|1|1|no part in smurf attacks'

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
have() { [[ -n $FX ]] || command -v "$1" >/dev/null 2>&1; }

bad() { # level name text : a --check finding; the first problem is the header's
	rw_chk "$1" "$2" "$3"
	[[ $1 == crit || $1 == warn ]] || return 0
	[[ -n $BAD && ! ($1 == crit && $BAD != crit*) ]] && return 0
	BAD="$1 $3"
}

# One line of the checklist. RESULT: p passes, f fails, u nobody could look, n not scored.
sc() { # weight result kind name argument value note [extra]
	local c=d
	case $2 in
	p) c=g SC_P=$((SC_P + $1)) SC_T=$((SC_T + $1)) ;;
	f)
		SC_T=$((SC_T + $1)) c=y
		(($1 >= 3)) && c=r
		;;
	u) SC_U=$((SC_U + $1)) ;;
	esac
	rw_row 0 "$3" "$4" "$5" "$6" "$c" "${8:-}" "$7"
}
sc_end() {
	local n
	((SC_T)) || return 0
	n=$((SC_P * 100 / SC_T))
	rw_fact score "$n"
	if ((SC_U * 3 > SC_T + SC_U)); then
		rw_fact unsure 1
		bad unknown score "$n%, but a third of it could not be looked at (root?)"
	elif ((n < SEC_SCORE_MIN)); then
		bad warn score "$n% of the hardening checks pass (from $SEC_SCORE_MIN%)"
	else bad ok score "$n%"; fi
}

glob_in() { # word pattern,pattern… : 0 when one fits
	local p IFS=,
	set -f
	for p in $2; do
		# shellcheck disable=SC2053
		if [[ $1 == $p ]]; then
			set +f
			return 0
		fi
	done
	set +f
	return 1
}
ssh_judge() { # name value -> JC g/y/r/d, JB (the weak words of a list), JW weight, JG good, JY why, JR rule ; 1 = not in the table
	local n r g w y x
	JC=d JB="" JW=0 JG="" JY="" JR=""
	while IFS='|' read -r n r g w y; do
		[[ $n == "$1" ]] || continue
		JW=$w JY=$y JR=$r JG=${g%% *}
		case $r in
		in) if [[ " $g " == *" $2 "* ]]; then JC=g; else JC=y; fi ;;
		le) if [[ $2 =~ ^[0-9]{1,6}$ ]] && ((10#$2 >= 1 && 10#$2 <= g)); then JC=g; else JC=y; fi ;;
		not)
			JC=g JG="-$g"
			local IFS=,
			set -f
			for x in $2; do glob_in "$x" "$g" && JB+="${JB:+, }$x" && JC=y; done
			set +f
			;;
		esac
		[[ $JC == y && $w == 3 ]] && JC=r
		return 0
	done <<<"$SSHD_BASE"
	return 1
}

by_password() { # "key value" lines : 0 = sshd takes a password, itself or through PAM
	[[ $'\n'$1 == *$'\npasswordauthentication yes'* ]] && return 0
	[[ $'\n'$1 == *$'\nusepam yes'* && ($'\n'$1 == *$'\nkbdinteractiveauthentication yes'* || $'\n'$1 == *$'\nchallengeresponseauthentication yes'*) ]]
}

lin_sshd() { # the sheet, and one line of the score per scored value
	local l k v seen=" " mine=" " f=$TD/mine m="" base="" n=0 what
	[[ -n $FX ]] && f=$SR$SSHD_FILE
	rc_of sshdT
	if [[ ! -e $SR$SSHD_CONF ]]; then
		rw_row 2 none sshd "" "not installed" d "" "no sshd_config: nobody logs in over SSH here"
		return
	fi
	if [[ ! -s $TD/sshdT || $RCN != 0 ]]; then
		if [[ $PRIV == none ]]; then what="needs root"; else what=unknown; fi
		rw_row 2 none sshd "" "$what" d "" "sshd -T shows the settings in use; $(head -n 1 "$TD/sshdT.err" 2>/dev/null)"
		sc 10 u none "SSH server" "" "$what" "its settings could not be read"
		bad unknown sshd "sshd -T gave no answer ($what)"
		return
	fi
	if [[ -r $f ]]; then
		while read -r k v; do
			[[ -z $k || $k == \#* ]] && continue
			[[ $mine == " " ]] && rw_grp 2 "SET BY THE TOOLBOX"
			mine+="$k "
			rw_row 2 mysshd "$k" "$k" "$v" d "$v" "in $SSHD_FILE; d takes it out"
		done <"$f"
	fi
	rw_grp 2 "IN USE (sshd -T)"
	while read -r k v; do
		[[ $seen == *" $k "* ]] && continue
		ssh_judge "$k" "$v" || continue
		seen+="$k "
		base+="$k $v"$'\n'
		l=$v
		[[ $JR == not ]] && l=${JB:+has $JB} && l=${l:-"no weak one"}
		what=$JY
		[[ $JC == [yr] ]] && what="$JY · x sets ${JG}"
		rw_row 2 sshd "$k" "$k" "$l" "$JC" "$v" "$what"
		if [[ $JC == [yr] ]]; then
			n=$((n + 1))
			sc "$JW" f sshd "sshd $k" "$k" "$l" "$what" "$v"
		elif [[ $JC == g ]]; then SC_P=$((SC_P + JW)) SC_T=$((SC_T + JW)); fi
	done <"$TD/sshdT"
	if ((n)); then
		if [[ $'\n'$base == *$'\npermitemptypasswords yes'* ]]; then bad crit sshd "sshd accepts empty passwords"; fi
		if [[ $'\n'$base == *$'\npermitrootlogin yes'* ]] && by_password "$base"; then bad warn sshd "root can log in with a password"; else bad ok sshd "$n values could be stricter"; fi
	else
		sc 0 n none "SSH server" "" "all good" "every value of the baseline is fine"
		bad ok sshd "every value of the baseline is fine"
	fi
	# What a Match block changes for those it is for.
	[[ -r $TD/sshdM ]] && while IFS= read -r l; do
		case $l in
		"M|"*)
			m=${l#M|}
			rw_grp 2 "MATCH ${m#[Mm]atch }"
			continue
			;;
		"A|"*)
			rw_row 2 none "(not shown)" "" "" d "" "${l#A|}"
			continue
			;;
		"N|"*)
			rw_row 2 none "(not shown)" "" unknown y "" "${l#N|}: look at it by hand"
			bad unknown sshd "${m:-Match} could not be looked at: ${l#N|}"
			continue
			;;
		esac
		read -r k v <<<"$l"
		ssh_judge "$k" "$v" || continue
		[[ $'\n'$base == *$'\n'"$k $v"$'\n'* ]] && continue
		rw_row 2 match "$k" "$k" "$v" "$JC" "$m" "$JY · set by a Match block: edit that by hand"
		if [[ $JC == r || ($JC == y && $k == *authentication) ]]; then
			sc "$JW" f match "sshd $k, some logins" "$k" "$v" "$m: edit that by hand" "$m"
			bad warn sshd "$k is $v for $m"
		fi
	done <"$TD/sshdM"
	return 0
}

lin_accounts() {
	local l a b n="" z=""
	rw_grp 0 ACCOUNTS
	while IFS=: read -r a _ b _; do [[ $b == 0 && $a != root ]] && z+="${z:+, }$a"; done <"$SR/etc/passwd"
	if [[ -n $z ]]; then sc 3 f owner "Second root account" users "$z" "user number 0 has every right; remove it unless you made it"; else sc 3 p none "Second root account" "" none "only root has user number 0"; fi
	rc_of shadow
	if [[ -r $TD/shadow && $RCN == 0 ]]; then
		z=""
		while IFS='|' read -r a b; do case $a in E) n+="${n:+, }$b" ;; W) z+="${z:+, }$b" ;; esac done <"$TD/shadow"
		if [[ -n $n ]]; then sc 3 f owner "Empty passwords" users "$n" "set a password or lock the account"; else sc 3 p none "Empty passwords" "" none "every account has a password or is locked"; fi
		if [[ -n $z ]]; then sc 2 f owner "Old password hashes" users "$z" "MD5 or DES: cracked in hours once stolen; a new password fixes it"; else sc 2 p none "Old password hashes" "" none "no MD5 or DES"; fi
	else sc 5 u none "Password hashes" "" "needs root" "/etc/shadow could not be read"; fi
	n=""
	for l in "$SR"/etc/security/pwquality.conf "$SR"/etc/security/pwquality.conf.d/*.conf; do
		[[ -r $l ]] && while IFS= read -r a || [[ -n $a ]]; do [[ $a =~ ^[[:space:]]*minlen[[:space:]]*=[[:space:]]*([0-9]{1,3}) ]] && n=${BASH_REMATCH[1]}; done <"$l"
	done
	z=0
	for l in "$SR"/etc/pam.d/common-password "$SR"/etc/pam.d/system-auth "$SR"/etc/pam.d/password-auth; do
		[[ -r $l ]] && while IFS= read -r a || [[ -n $a ]]; do [[ $a != \#* && $a =~ pam_(pwquality|passwdqc|cracklib)\.so ]] && z=1; done <"$l"
	done
	if [[ ! -d $SR/etc/pam.d ]]; then
		:
	elif ((z)); then
		if [[ -n $n ]] && ((10#$n < 8)); then sc 1 f none "Password rules" "" "from $n characters" "raise minlen in /etc/security/pwquality.conf"; else sc 1 p none "Password rules" "" "$([[ -n $n ]] && echo "from $n characters" || echo checked)" "new passwords are checked (PAM)"; fi
	else sc 1 f none "Password rules" "" none "new passwords are not checked: install libpam-pwquality (Debian) or libpwquality"; fi
	n=""
	[[ -r $SR/etc/login.defs ]] && while read -r a b _; do [[ $a == UMASK ]] && n=$b; done <"$SR/etc/login.defs"
	case $n in
	"") ;;
	*[2367][2367] | *[2367]7 | *27 | *77 | 0[2367]7) sc 1 p none "New files" "" "umask $n" "not writable for others" ;;
	*[2367]) sc 1 p none "New files" "" "umask $n" "others can read, not write" ;;
	*) sc 1 f none "New files" "" "umask $n" "everybody could write them: UMASK in /etc/login.defs" ;;
	esac
}

lin_kern() {
	local k g w why v a i
	rw_grp 0 KERNEL
	while IFS='|' read -r k g w why; do
		v=$SR/proc/sys/${k//.//}
		[[ -e $v ]] || continue
		if [[ $k == *.all.accept_redirects ]]; then # one interface that takes them is enough
			a=""
			for v in "${v%/all/*}"/*/accept_redirects; do
				i=${v%/*} i=${i##*/}
				case $i in lo | veth* | *.*) continue ;; esac
				rw_rd "$v"
				[[ $V == 0 ]] || a+="${a:+ }${k%%.conf.*}.conf.$i.accept_redirects"
			done
			if [[ -n $a ]]; then sc "$w" f sysctl "$k" "$a" "accepted" "$why · ${a// /, } should be 0" 0; else sc "$w" p none "$k" "" 0 "$why"; fi
			continue
		fi
		rw_rd "$v"
		if [[ -z $V ]]; then sc "$w" u none "$k" "" "needs root" "$why"; elif [[ " $g " == *" $V "* ]]; then sc "$w" p none "$k" "" "$V" "$why"; else sc "$w" f sysctl "$k" "$k" "$V" "$why · ${g%% *} is better" "${g%% *}"; fi
	done <<<"$KERN_BASE"
}

lin_modes() { # what others must not write, or not even read
	local m u f r fix why n=0
	rw_grp 0 "FILES AND SERVICES"
	[[ -r $TD/modes ]] && while read -r m _ u _ f; do
		f=/${f#*" /"}
		[[ ${#m} -ge 10 ]] || continue
		fix="" why=""
		case $f in
		/etc/shadow | /etc/gshadow | /etc/shadow- | /etc/gshadow- | /etc/sudoers | /etc/ssh/ssh_host_*_key) [[ ${m:7:3} == --- ]] || fix=o-rwx why="others can read it" ;;
		esac
		if [[ $m != l* ]]; then
			case $f in
			*/spool/cron/crontabs | */bin | */sbin) [[ ${m:8:1} == w ]] && fix=o-w why="everybody can put a file into it" ;; # crontabs belongs to the group of crontab(1)
			*) [[ ${m:5:1}${m:8:1} == *w* && -z $fix ]] && fix=go-w why="others can write it" ;;
			esac
			[[ $u == 0 ]] || { [[ -n $fix ]] || { fix=owner why="it does not belong to root"; }; }
		fi
		[[ -n $fix ]] || continue
		n=$((n + 1))
		if [[ $fix == owner ]]; then sc 3 f none "$f" "" "user number $u" "$why: look why, then chown root"; else sc 3 f mode "$f" "$f" "${m:0:10}" "$why · x runs chmod $fix" "$fix"; fi
	done <"$TD/modes"
	if [[ ! -s $TD/modes ]]; then sc 3 u none "File modes" "" unknown "ls gave no answer"; elif ((! n)); then sc 3 p none "File modes" "" good "passwords, sudo, SSH keys, cron and the PATH folders"; fi
	n=""
	for f in "$SR/proc/net/tcp" "$SR/proc/net/tcp6"; do
		[[ -r $f ]] && while read -r _ m _ r _; do
			[[ $r == 0A ]] || continue
			case ${m##*:} in 0017) u=telnet ;; 0200) u=rexec ;; 0201) u=rlogin ;; 0202) u=rsh ;; 0015) u=ftp ;; *) continue ;; esac
			[[ ", $n, " == *", $u, "* ]] || n+="${n:+, }$u"
		done <"$f"
	done
	if [[ -n $n ]]; then sc 2 f owner "Old services" ports "$n" "passwords cross the network in the clear: use SSH"; else sc 2 p none "Old services" "" none "no telnet, rsh, rlogin or ftp port is open"; fi
	rc_of auto
	n=""
	[[ -r $TD/auto ]] && while IFS= read -r r; do n=$r; done <"$TD/auto"
	if [[ $n == only ]]; then sc 2 f owner "Automatic updates" updates "only fetched" "nothing installs them: apply_updates = yes in /etc/dnf/automatic.conf"; elif [[ $n == on ]]; then sc 2 p none "Automatic updates" "" on "security updates install themselves"; elif [[ -e $TD/auto ]]; then sc 2 f owner "Automatic updates" updates off "holes stay open until somebody updates"; fi
	n=0
	[[ -r $TD/blk ]] && while read -r r; do [[ $r == crypt ]] && n=1; done <"$TD/blk"
	sc 0 n none "Disk encryption" "" "$( ((n)) && echo yes || echo "not seen")" "it protects a stolen disk, not a running server; not part of the score"
	rc_of grub
	if [[ -r $TD/grub ]]; then sc 0 n none "Boot menu password" "" "$([[ -s $TD/grub ]] && echo set || echo none)" "matters when strangers reach the console; not part of the score"; fi
}

lin_mac() {
	local l n=0 m c=0 e=0 a b who h=0
	if [[ -s $TD/getenforce ]]; then
		read -r m <"$TD/getenforce"
		b=""
		[[ -r $SR/etc/selinux/config ]] && while IFS= read -r l; do [[ $l == SELINUX=* ]] && b=${l#*=}; done <"$SR/etc/selinux/config"
		case $m in Enforcing) c=g ;; Permissive) c=y ;; *) c=r ;; esac
		rw_row 3 selinux SELinux "$m" "$m" "$c" "$b" "${b:+after a restart: $b · }$([[ $m == Disabled ]] && echo "switch it on in /etc/selinux/config, first as permissive" || echo "t switches enforcing and permissive")"
		if [[ $m == Enforcing ]]; then sc 2 p none "Confinement" "" "SELinux enforcing" "a broken program cannot leave its corner"; else sc 2 f owner "Confinement" "-" "SELinux ${m:-unknown}" "sheet MAC"; fi
		n=1
	fi
	rw_rd "$SR/sys/module/apparmor/parameters/enabled"
	if [[ $V == Y ]]; then
		n=1 c=0
		if [[ -s $TD/aa ]]; then
			while IFS= read -r l; do case $l in *"(enforce)") e=$((e + 1)) ;; *) c=$((c + 1)) ;; esac done <"$TD/aa"
			rw_row 3 none AppArmor "" on "$( ((e)) && echo g || echo y)" "" "$e profiles enforce, $c only complain"
			if ((e)); then sc 2 p none "Confinement" "" "AppArmor, $e profiles" "a broken program cannot leave its corner"; else sc 2 f none "Confinement" "" "AppArmor, no profile" "nothing is confined: install apparmor-profiles"; fi
		else
			rw_row 3 none AppArmor "" on d "" "$([[ $PRIV == none ]] && echo "its profiles need root" || echo "no profile is loaded")"
			sc 2 u none "Confinement" "" "AppArmor" "its profiles could not be read"
		fi
	fi
	if ((! n)); then
		rw_row 3 none "Confinement" "" none y "" "neither SELinux nor AppArmor runs in this kernel"
		sc 2 f none "Confinement" "" none "neither SELinux nor AppArmor runs"
	fi
	rc_of denied
	if [[ -r $TD/denied && $RCN == 0 ]]; then
		m=0
		while IFS='|' read -r a b who l; do
			if [[ $a == H ]]; then
				h=$b
				continue
			fi
			((m++)) || rw_grp 3 "DENIED IN THE LAST 24 HOURS"
			rw_row 3 none "$who" "" "${b}×" "$( ((b >= 10)) && echo y || echo d)" "" "$l"
		done <"$TD/denied"
		((m)) || rw_row 3 none "Denied, 24 hours" "" none g "" "nothing was stopped"
		if ((h >= SEC_MAC_WARN)); then bad warn mac "$h denials in the last hour"; elif ((n)); then bad ok mac "$h denials in the last hour"; fi
	elif ((n)); then
		if [[ $PRIV == none ]]; then bad na mac "the kernel log needs root"; else bad unknown mac "the kernel log gave no answer in time"; fi
	fi
	if [[ -s $TD/aa ]]; then
		rw_grp 3 "APPARMOR PROFILES"
		while IFS= read -r l; do
			a=${l% (*} b=${l##*\(} b=${b%)}
			rw_row 3 aap "$a" "$a" "$b" "$([[ $b == enforce ]] && echo g || echo y)" "" ""
		done <"$TD/aa"
	fi
	return 0
}

lin_bans() {
	local l jail="" run=0 a b n=0 seen=" " wl=" " mine="" up=1 c done=0 want=" "
	local -a jl=() ban=()
	if [[ -e $SR/etc/fail2ban/jail.conf || -s $TD/f2b ]]; then
		rc_of f2b
		if [[ ! -r $TD/f2b ]]; then
			rw_row 1 none fail2ban "" "needs root" d "" "its jails can only be read as root"
			sc 2 u none "Ban repeated failures" "" "fail2ban" "needs root"
			bad na jails "needs root"
		else
			while IFS= read -r l; do
				case $l in
				DOWN) up=0 done=1 ;;
				END) done=1 ;;
				"E|"*) want+="${l#E|} " ;;
				"J|"*)
					jail=${l#J|}
					jl+=("$jail|0|0|")
					n=$((${#jl[@]} - 1))
					;;
				*"Currently banned:"*) jl[n]="$jail|${l##*[!0-9]}|${jl[$n]#*|*|}" ;;
				*"Total banned:"*) jl[n]="${jl[$n]%|*|*}|${l##*[!0-9]}|" ;;
				"B|"*)
					l=${l#B|}
					a=${l%%[[:space:]]*}
					[[ $l == *" = "* ]] && b=${l##* = } || b=""
					ban+=("$a|$jail|$b|${l#*[[:space:]]}")
					;;
				"I|"*) # ignored addresses
					a=${l#I|}
					[[ $wl == *" $a "* ]] || wl+="$a "
					;;
				esac
			done <"$TD/f2b"
			rw_grp 1 "FAIL2BAN JAILS"
			if ((done)); then rw_fact f2b 1; else
				rw_row 1 none fail2ban "" "no full answer" y "" "it took too long (SEC_TMO=$TMO): some of its jails and bans are missing here"
				bad unknown jails "fail2ban gave no full answer in time"
			fi
			if ((! up)); then
				rw_row 1 owner fail2ban services stopped r "" "installed but not running: nothing is banned"
				sc 2 f owner "Ban repeated failures" services "fail2ban stopped" "start it"
				bad crit jails "fail2ban is installed but does not run"
			elif ((! ${#jl[@]})); then
				rw_row 1 none fail2ban "" "no jail" y "" "it runs, but no jail does: i adds one, t switches one on"
				sc 2 f none "Ban repeated failures" "" "no jail" "fail2ban runs but watches nothing"
				bad warn jails "fail2ban runs without a jail"
			fi
			for l in ${jl[@]+"${jl[@]}"}; do
				IFS='|' read -r jail a b _ <<<"$l"
				seen+="$jail "
				rw_row 1 jail "$jail" "$jail" on g "" "$a banned now, $b since the start"
			done
			if ((up && ${#jl[@]})); then
				sc 2 p none "Ban repeated failures" "" "fail2ban, ${#jl[@]} jail$( ((${#jl[@]} > 1)) && echo s)" "who fails too often is shut out"
				rw_fact jails "${#jl[@]}"
			fi
			jail=""
			[[ -r $SR$JAIL_FILE ]] && while IFS= read -r l || [[ -n $l ]]; do
				case $l in
				"["*"]")
					jail=${l#[} jail=${jail%]}
					[[ $jail == DEFAULT ]] || mine+=" $jail"
					;;
				enabled*=*false*)
					[[ $seen == *" $jail "* ]] || rw_row 1 jail "$jail" "$jail" off y "" "switched off in $JAIL_FILE; t switches it on"
					seen+="$jail "
					;;
				enabled*=*true*)
					if ((up)) && [[ $seen != *" $jail "* ]]; then
						rw_row 1 jail "$jail" "$jail" down r "" "it should run: T shows why it does not"
						bad crit jails "the jail $jail does not run"
						seen+="$jail "
					fi
					;;
				esac
			done <"$SR$JAIL_FILE"
			for jail in $want; do
				[[ $seen == *" $jail "* ]] && continue
				rw_row 1 jail "$jail" "$jail" down r "" "it is switched on, but does not run: T or its log shows why"
				bad crit jails "the jail $jail does not run"
				seen+="$jail "
			done
			((up && ${#jl[@]})) && bad ok jails "${#jl[@]} jails run"
			((${#ban[@]})) && rw_grp 1 "BANNED BY FAIL2BAN"
			n=0
			for l in ${ban[@]+"${ban[@]}"}; do
				IFS='|' read -r a jail b c <<<"$l"
				c=${c%% +*} c=${c#"${c%%[![:space:]]*}"}
				NT_CC=""
				((n++ < 50)) && nt_country "$a" # a process for each: not for a list of thousands
				rw_row 1 ban "$a" "$a" "$jail" d "$jail" "${NT_CC:+from $NT_CC · }until ${b:-unknown}${c:+ · since $c}"
			done
			if [[ $wl != " " ]]; then
				rw_grp 1 "NEVER BANNED"
				for a in $wl; do rw_row 1 allow "$a" "$a" allowed g "" "d takes it off, when the toolbox put it there"; done
			fi
		fi
	else
		if [[ ! -s $TD/cs && -e $TD/csbin ]]; then
			rw_row 1 none CrowdSec "" "$([[ $PRIV == none ]] && echo "needs root" || echo "no answer")" d "" "its decisions could not be read"
			sc 2 u none "Ban repeated failures" "" CrowdSec "its decisions could not be read"
			bad unknown jails "CrowdSec gave no answer"
		elif [[ ! -s $TD/cs ]]; then
			rw_row 1 none "Bans" "" none y "" "neither fail2ban nor CrowdSec is installed: nobody stops password guessing"
			sc 2 f none "Ban repeated failures" "" none "install fail2ban or CrowdSec"
			bad na jails "neither fail2ban nor CrowdSec is here"
		fi
	fi
	if [[ -s $TD/cs ]]; then
		n=0
		while IFS='|' read -r b c jail up a l; do
			((n++)) || rw_grp 1 "BANNED BY CROWDSEC"
			rw_row 1 csban "$b" "$b" "$c" d "" "${jail:+from $jail · }for $up${l:+ · since $l} · $a"
		done < <(LC_ALL=C awk "$CS_TRIM" "$TD/cs" | LC_ALL=C awk "$UT_FLAT_AWK" | LC_ALL=C awk "$CS_AWK")
		((n)) || rw_row 1 none CrowdSec "" "no decision" g "" "it runs, nobody is banned"
		[[ -e $SR/etc/fail2ban/jail.conf ]] || {
			sc 2 p none "Ban repeated failures" "" CrowdSec "who fails too often is shut out"
			bad ok jails "CrowdSec answers"
		}
	fi
	return 0
}

lin_files() { # the last file scan: state/files, against state/suid.base
	local k m u p f=$STATE_DIR/files base=$'\n' at="" n=0 w=0 new=0 l
	[[ -n $FX && -z ${SEC_STATE:-} ]] && f=$FX/files
	if [[ ! -r $f ]]; then
		rw_row 4 none "File scan" "" never d "" "R looks for SUID programs and files everybody can write; it reads every folder and takes minutes"
		bad na suid "no file scan yet"
	else
		[[ -r ${f%/*}/suid.base ]] && base+=$(cat "${f%/*}/suid.base")$'\n'
		while IFS='|' read -r k m u p; do
			case $k in
			T)
				at=$m
				rw_when "$m"
				rw_row 4 none "File scan" "" "$V" d "" "R scans again, A accepts the SUID programs below as known"
				rw_grp 4 "SUID AND SGID PROGRAMS"
				;;
			S)
				n=$((n + 1)) l=""
				[[ $base == *$'\n'"$p"$'\n'* ]] || {
					new=$((new + 1))
					l="NEW since the accepted list · "
				}
				if [[ $u == 0 ]]; then
					rw_row 4 suid "$p" "$p" "$([[ -n $l ]] && echo new || echo "no package")" "$([[ -n $l ]] && echo r || echo y)" "$m" "${l}no package owns it: it runs with the rights of its owner, find out where it is from"
				else rw_row 4 suid "$p" "$p" "$([[ -n $l ]] && echo new || echo known)" "$([[ -n $l ]] && echo y || echo g)" "$m" "$l$m${u:+ · from a package}"; fi
				;;
			W)
				((w++)) || rw_grp 4 "EVERYBODY CAN WRITE"
				rw_row 4 ww "$p" "$p" "$([[ $m == d ]] && echo folder || echo file)" y o-w "$([[ $m == d ]] && echo "without the sticky bit anybody can delete what others put there" || echo "anybody can change it") · x runs chmod o-w"
				;;
			X) rw_row 4 none "More" "" "$m" d "" "only the first are listed" ;;
			esac
		done <"$f"
		if ((new)); then
			sc 2 f owner "SUID programs" "-" "$new new" "sheet FILES: not on the accepted list"
			bad warn suid "$new new SUID / SGID programs"
		elif [[ -z $FX && $at =~ ^[0-9]+$ ]] && ((NOW0 + SECONDS - at > SEC_SCAN_DAYS * 86400)); then
			sc 2 u none "SUID programs" "" "old scan" "the last one is of $V: R scans again"
			bad warn suid "the last file scan is of $V (SEC_SCAN_DAYS=$SEC_SCAN_DAYS)"
		else
			sc 2 p none "SUID programs" "" "$n, all known" "scan of $V"
			bad ok suid "none is new"
		fi
		if ((w)); then sc 2 f owner "Files everybody can write" "-" "$w" "sheet FILES"; else sc 2 p none "Files everybody can write" "" none ""; fi
	fi
	# Results of the other scanners, when R ran them: name|epoch|rc|text
	f=${f%/*}/scans n=0
	[[ -r $f ]] && while IFS='|' read -r k at m p; do
		((n++)) || rw_grp 4 "OTHER SCANNERS"
		rw_when "$at"
		case $m in
		0) rw_row 4 none "$k" "" clean g "" "$V · $p" ;;
		1) rw_row 4 none "$k" "" "look at it" r "" "$V · $p" ;;
		*) rw_row 4 none "$k" "" failed y "" "$V · it did not finish: $p" ;;
		esac
		if [[ $k == aide ]]; then [[ -n $FX || ! $at =~ ^[0-9]+$ ]] || ((NOW0 + SECONDS - at <= SEC_SCAN_DAYS * 86400)) || bad warn aide "the last run is of $V (SEC_SCAN_DAYS=$SEC_SCAN_DAYS)"; case $m in 0) bad ok aide "nothing changed ($V)" ;; 1) bad crit aide "files changed: $p ($V)" ;; *) bad unknown aide "the last run failed ($V)" ;; esac fi
	done <"$f"
	return 0
}

lin_audit() {
	local l k v n=0 on=""
	if [[ ! -e $TD/aus ]]; then
		if [[ -e $SR/etc/audit/auditd.conf && $PRIV == none ]]; then rw_row 5 none auditd "" "needs root" d "" "its rules can only be read as root"; else rw_row 5 none auditd "" "not installed" d "" "it records who did what (package audit or auditd); not needed on every machine"; fi
		return
	fi
	while read -r k v _; do
		case $k in
		enabled) on=$v ;;
		lost) [[ $v =~ ^[1-9] ]] && rw_row 5 none "Lost records" "" "$v" y "" "the queue ran full: raise -b in the rules" ;;
		backlog) rw_row 5 none "Waiting records" "" "$v" d "" "" ;;
		pid) [[ $v == 0 ]] && on=nodaemon ;;
		esac
	done <"$TD/aus"
	case $on in
	1) rw_row 5 none auditd "" on g "" "records are written" ;;
	2) rw_row 5 none auditd "" "on, locked" g "" "the rules cannot change before a restart" ;;
	nodaemon) rw_row 5 owner auditd services "not running" y "" "the kernel records, but nobody writes it to /var/log/audit" ;;
	0) rw_row 5 none auditd "" off y "" "auditctl -e 1 switches it on" ;;
	*) rw_row 5 none auditd "" unknown d "" "$(head -n 1 "$TD/aus.err" 2>/dev/null)" ;;
	esac
	[[ -s $TD/aul ]] && while IFS= read -r l; do
		[[ $l == "No rules" ]] && break
		((n++)) || rw_grp 5 RULES
		v=""
		[[ $l =~ (-k\ |key=)([^\ ]+) ]] && v=${BASH_REMATCH[2]}
		rw_row 5 none "$l" "" "${v:-no key}" d "" ""
	done <"$TD/aul"
	((n)) || rw_row 5 none Rules "" none d "" "nothing special is watched; see /usr/share/doc/audit*/rules for ready sets"
	n=0
	[[ -s $TD/aur ]] && while IFS= read -r l; do
		[[ $l =~ ^Number\ of\ ([^:]+):\ +([0-9]+)$ ]] || continue
		((BASH_REMATCH[2])) || continue
		((n++)) || rw_grp 5 TODAY
		k=d
		case ${BASH_REMATCH[1]} in *failed* | *anomal* | "AVC's") k=y ;; esac
		rw_row 5 none "${BASH_REMATCH[1]}" "" "${BASH_REMATCH[2]}" "$k" "" ""
	done <"$TD/aur"
	return 0
}

# As root, in one sh each. A Match block is asked for with the first user, address
# or host it names.
# shellcheck disable=SC2016
SSHD_T_SH='o=$(sshd -T 2>&1) && { printf "%s\n" "$o"; exit 0; }
case $o in *"connection test spec"*) exec sshd -T -C user=nobody,host=localhost,addr=127.0.0.1,laddr=127.0.0.1,lport=22 ;; esac
printf "%s\n" "$o" >&2; exit 1' # a Match on a port or address of this machine makes plain -T fail
# shellcheck disable=SC2016
SSHD_M_SH='d=/etc/ssh; [ -e $d/sshd_config ] || d=/usr/etc/ssh
cat $d/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null | sed "s/^[ 	]*//" | grep -i "^match[ 	=]" | sort -u | { n=0; while read -r l; do
	n=$((n + 1)); if [ $n -gt 40 ]; then echo "M|Match blocks after the 40th"; echo "N|there are too many"; break; fi
	set -f; set -- $l; shift
	u=nobody h=localhost a=127.0.0.1 la=127.0.0.1 p=22 why= all=
	case "$(printf %s "$1" | tr A-Z a-z)" in all) all=1 ;; esac
	while [ $# -ge 2 ]; do
		k=$(printf %s "$1" | tr A-Z a-z); v=${2%%,*}; shift 2
		case $v in !*) why="it starts with an exception" ;; esac
		case $k in
		user) u=$(printf %s "$v" | tr "*?" "xx") ;;
		host) h=$(printf %s "$v" | tr "*?" "xx") ;;
		address | localaddress) # a real address that fits the pattern
			v=$(printf %s "${v%%/*}" | tr "*?" "11")
			case $v in *::*) ;; *:*:*:*:*:*:*:*) ;; *:*) v=$v::1 ;; *.*.*.*) ;; *.*.*) v=$v.1 ;; *.*) v=$v.1.1 ;; *) v=$v.1.1.1 ;; esac
			if [ $k = address ]; then a=$v; else la=$v; fi ;;
		localport) p=$v ;;
		group) u=$({ getent group "$v" || grep "^$v:" /etc/group; } 2>/dev/null | head -n 1 | cut -d: -f4 | cut -d, -f1); [ -n "$u" ] || why="the group $v has no member to ask for" ;;
		*) why="it asks for $k" ;;
		esac
	done
	echo "M|$l"
	if [ -n "$all" ]; then echo "A|it is for everybody, and part of the values above"
	elif [ -n "$why" ]; then echo "N|$why"; else sshd -T -C "user=$u,host=$h,addr=$a,laddr=$la,lport=$p" 2>/dev/null || echo "N|sshd gave no answer for it"; fi
done; }'
# shellcheck disable=SC2016
# cscli's JSON, flattened: "address|reason|country|time left|origin|since" per decision. The
# country is CrowdSec's own, from its database; an alert has the time, its decisions do not.
# CS_TRIM leaves out the events of an alert: most of the text, and slow to take apart.
CS_TRIM='skip != "" { if ($0 == skip "]" || $0 == skip "],") skip = ""; next }
/^ *"events": \[$/ { skip = $0; sub(/".*$/, "", skip); next }
{ print }'
CS_AWK='
{
	p = index($0, "\t"); k = substr($0, 1, p - 1); v = substr($0, p + 1)
	gsub(/\|/, "!", v); gsub(/\\"/, "\"", v); gsub(/\\\\/, "\\", v)
	n = split(k, a, ".")
	if (n == 2 && a[2] == "created_at" && v ~ /^[0-9-]+T[0-9:]+/) at[a[1]] = substr(v, 1, 10) " " substr(v, 12, 5) (v ~ /Z$/ ? " UTC" : "")
	else if (n == 3 && a[2] == "source" && a[3] == "cn") cn[a[1]] = v
	else if (n == 4 && a[2] == "decisions") {
		if (a[4] == "value") { id[++N] = a[1]; nr[N] = a[1] "." a[3]; ip[N] = v } else d[a[1] "." a[3], a[4]] = v
	}
}
END { for (i = 1; i <= N; i++) print ip[i] "|" d[nr[i], "scenario"] "|" cn[id[i]] "|" d[nr[i], "duration"] "|" d[nr[i], "origin"] "|" at[id[i]] }'
F2B_SH='fail2ban-client ping >/dev/null 2>&1 || { echo DOWN; exit 0; }
for j in $(fail2ban-client status 2>/dev/null | sed -n "s/.*Jail list:[ 	]*//p" | tr "," " "); do
	echo "J|$j"
	fail2ban-client status "$j" 2>/dev/null | grep "banned:"
	fail2ban-client get "$j" banip --with-time 2>/dev/null | sed "/^$/d; s/^/B|/"
	fail2ban-client get "$j" ignoreip 2>/dev/null | sed -n "s/^[|\`]- */I|/p"
done
fail2ban-client -d 2>/dev/null | sed -n "s/^..add[^A-Za-z0-9]*\([A-Za-z0-9_-]*\).*/E|\1/p" # those that should run
echo END'
# Denials of the last day, counted by program and target: H|last hour, D|count|who|what
# shellcheck disable=SC2016
DENY_SH='{ if [ -s /var/log/audit/audit.log ]; then tail -n 50000 /var/log/audit/audit.log; else journalctl -q -k --no-pager --since -24h 2>/dev/null || dmesg; fi; } | awk -v now="$1" '\''
function val(k,  s) { if (!match($0, "(^|[ ,])" k "=")) return ""; s = substr($0, RSTART + RLENGTH); if (s ~ /^"/) { s = substr(s, 2); sub(/".*/, "", s) } else sub(/[ ,].*/, "", s); return s }
/apparmor="DENIED"/ || /avc: +denied/ {
	t = 0
	if (match($0, /audit\([0-9]+/)) { t = substr($0, RSTART + 6, RLENGTH - 6) + 0; if (now - t > 86400) next }
	if (/avc: +denied/) { a = $0; sub(/.*\{ */, "", a); sub(/ *\}.*/, "", a); split(val("scontext"), q, ":"); split(val("tcontext"), z, ":"); w = val("comm") " (" q[3] ")"; x = a " on " val("tclass") " " (val("path") != "" ? val("path") : val("name")) " (" z[3] ")" }
	else { w = val("profile"); x = val("operation") " " val("name") " (" val("requested_mask") ")" }
	gsub(/[|]/, "!", w); gsub(/[|]/, "!", x); n[w "|" x]++; if (t && now - t < 3600) h++
}
END { print "H|" h + 0; for (k in n) print "D|" n[k] "|" k }'\'' | sort -t"|" -k1,1r -k2,2nr | head -n 60'
# Do security updates install themselves? on, only (fetched), off; nothing when it cannot be told.
# shellcheck disable=SC2016
AUTO_SH='if command -v apt-config >/dev/null; then
	if command -v unattended-upgrade >/dev/null && apt-config dump APT::Periodic::Unattended-Upgrade | grep -q "\"[1-9]"; then echo on; else echo off; fi
elif command -v dnf >/dev/null || command -v yum >/dev/null; then
	command -v systemctl >/dev/null || exit 0
	on() { systemctl is-enabled "$1" 2>/dev/null | grep -qx enabled; }
	yes() { grep -qiE "^[ 	]*apply_updates[ 	]*=[ 	]*(yes|true|1)" "$1" 2>/dev/null; }
	if on dnf-automatic-install.timer; then echo on
	elif on dnf-automatic.timer || on dnf5-automatic.timer; then if yes /etc/dnf/automatic.conf; then echo on; else echo only; fi
	elif on yum-cron.service; then if yes /etc/yum/yum-cron.conf; then echo on; else echo only; fi
	else echo off; fi
fi'
# No hash ever leaves this awk: only the names of accounts.
SHADOW_AWK='$2 == "" { print "E|" $1 } $2 ~ /^!*\$1\$/ || ($2 !~ /^[!*$_]/ && length($2) == 13) { print "W|" $1 }'

collect_linux() {
	local BAD="" SC_P=0 SC_T=0 SC_U=0 f
	local -a ml=()
	PATH=$PATH:/usr/sbin:/sbin
	[[ -z $FX && ${EUID:-1} != 0 ]] && { if sudo -n true 2>/dev/null; then PRIV=(sudo -n); else PRIV=none; fi; }
	[[ -n $FX && -e $FX/noroot ]] && PRIV=none
	rw_fact root "$([[ $PRIV == none ]] && echo no || echo yes)"
	if have sshd; then
		capr sshdT sh -c "$SSHD_T_SH"
		capr mine cat "$SSHD_FILE"
		capr sshdM sh -c "$SSHD_M_SH"
	fi
	capr shadow awk -F: "$SHADOW_AWK" /etc/shadow
	for f in /etc/passwd /etc/group /etc/shadow /etc/gshadow /etc/shadow- /etc/gshadow- /etc/sudoers /etc/sudoers.d /etc/ssh /etc/ssh/sshd_config /etc/ssh/ssh_host_*_key /etc/crontab /etc/cron.* /var/spool/cron/crontabs /usr/local/sbin /usr/local/bin /usr/sbin /usr/bin /sbin /bin /root; do [[ -z $FX && -e $f && ! -L $f ]] && ml+=("$f"); done
	[[ -n $FX ]] || cap modes ls -ldn "${ml[@]}"
	cap auto sh -c "$AUTO_SH"
	have lsblk && cap blk lsblk -rno TYPE
	# shellcheck disable=SC2016
	[[ -z $FX && -d /boot/grub || -d /boot/grub2 ]] && capr grub sh -c 'grep -lsE "^[^#]*(password_pbkdf2|GRUB2_PASSWORD=)" /boot/grub/grub.cfg /boot/grub2/grub.cfg /boot/grub2/user.cfg; exit 0'
	have fail2ban-client && capr f2b sh -c "$F2B_SH"
	[[ -z $FX ]] && have cscli && : >"$TD/csbin"
	have cscli && capr cs cscli decisions list -o json
	have getenforce && cap getenforce getenforce
	[[ -z $FX && -e /sys/module/apparmor ]] && capr aa cat /sys/kernel/security/apparmor/profiles
	capr denied sh -c "$DENY_SH" sh "$((NOW0 + SECONDS))"
	if have auditctl; then
		capr aus auditctl -s
		capr aul auditctl -l
		capr aur aureport --summary -ts today
	fi
	wait
	lin_accounts
	rw_grp 0 "SSH AND NETWORK"
	lin_sshd
	lin_bans
	lin_kern
	lin_modes
	lin_mac
	lin_files
	lin_audit
	sc_end
	rw_fact bad "$BAD"
}

collect_macos() {
	local BAD="" SC_P=0 SC_T=0 SC_U=0
	cap spctl spctl --status
	cap csr csrutil status
	cap fde fdesetup status
	cap fw /usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate
	cap upd defaults read /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall
	cap lock sysadminctl -screenLock status
	wait
	rw_grp 0 "THIS MAC"
	mac_one spctl "assessments enabled" 3 Gatekeeper "programs are checked before they start" "sudo spctl --master-enable"
	mac_one csr "status: enabled" 3 "System Integrity Protection" "the system's own files cannot be changed" "csrutil enable, in Recovery"
	mac_one fde "FileVault is On" 2 FileVault "a stolen Mac shows nothing" "System Settings › Privacy & Security"
	mac_one fw "enabled" 2 Firewall "programs need permission to be reached" "the firewall tool switches it on"
	mac_one upd "1" 2 "Security updates" "they install themselves" "System Settings › General › Software Update"
	rw_row 1 none Bans "" "Linux only" d "" "fail2ban and CrowdSec"
	rw_row 2 none sshd "" "Linux only" d "" "System Settings › General › Sharing › Remote Login"
	rw_row 3 none "System Integrity Protection" "" "sheet SCORE" d
	rw_row 4 none "File scan" "" "Linux only" d
	rw_row 5 none Audit "" "Linux only" d
	sc_end
	rw_fact bad "$BAD"
}
mac_one() { # file good weight name why fix
	local t=""
	[[ -r $TD/$1 ]] && t=$(cat "$TD/$1")
	t=${t%%$'\n'*}
	if [[ -z $t ]]; then sc "$3" u none "$4" "" unknown "it gave no answer"; elif [[ $1 == upd && $t != [01] ]]; then sc "$3" u none "$4" "" unknown "it gave no answer"; elif [[ ($t == *"$2"* && $t != *"not $2"*) || $t == *"block all"* ]]; then sc "$3" p none "$4" "" on "$5"; else sc "$3" f none "$4" "" off "$5 · $6"; fi
}

# One PowerShell start, fed on stdin, one statement per line (5.1).
IFS= read -r -d "" SEC_PS <<'PS' || true
$ErrorActionPreference='SilentlyContinue'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
$m=Get-MpComputerStatus;if($m){'av='+$m.RealTimeProtectionEnabled+'|'+$m.AntivirusSignatureAge+'|'+$m.IsTamperProtected+'|'+$m.AMRunningMode}
Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct|ForEach-Object{'avp='+$_.displayName+'|'+$_.productState}
Get-NetFirewallProfile|ForEach-Object{'fw='+$_.Name+'|'+$_.Enabled}
$u=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System';'uac='+$u.EnableLUA+'|'+$u.ConsentPromptBehaviorAdmin
$t=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server').fDenyTSConnections;$n=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp').UserAuthentication;'rdp='+$t+'|'+$n
'smb1='+(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\mrxsmb10').Start+'|'+(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters').SMB1
'lsa='+(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa').RunAsPPL
'sb='+(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State').UEFISecureBootEnabled
$b=(New-Object -ComObject Shell.Application).NameSpace($env:SystemDrive).Self.ExtendedProperty('System.Volume.BitLockerProtection');'bl='+$b
'guest='+(Get-LocalUser|Where-Object{$_.SID -like '*-501'}).Enabled
'end=1'
PS
sec_ps() { printf '%s\n' "$SEC_PS" | nt_nopc powershell.exe -NoProfile -NonInteractive -Command -; }

win_one() { # weight 0/1/"" name good-text bad-text why : 1 passes, 0 fails, "" unknown
	case $2 in
	1) sc "$1" p none "$3" "" "$4" "$6" ;;
	0) sc "$1" f none "$3" "" "$5" "$6" ;;
	*) sc "$1" u none "$3" "" unknown "Windows did not tell" ;;
	esac
}
collect_windows() {
	local BAD="" SC_P=0 SC_T=0 SC_U=0 l k v a b c d end=0 fw="" av="" avp="" uac="" rdp="" smb="" lsa="" sb="" bl="" g="" x avon=0 fwn=0
	TMO=$((TMO * 3)) cap ps sec_ps
	wait
	[[ -r $TD/ps ]] && while IFS= read -r l; do
		l=${l%$'\r'}
		k=${l%%=*} v=${l#*=}
		case $k in
		av) av=$v ;;
		avp) avp+="${avp:+, }${v%|*}"
			x=${v##*|}
			[[ ${v%|*} != *Defender* && $x =~ ^[0-9]{1,9}$ ]] && (((x >> 12 & 15) == 1)) && avon=1 ;;
		fw)
			fwn=$((fwn + 1))
			[[ $v == *"|True" ]] || fw+="${fw:+, }${v%|*}"
			;;
		uac) uac=$v ;;
		rdp) rdp=$v ;;
		smb1) smb=$v ;;
		lsa) lsa=$v ;;
		sb) sb=$v ;;
		bl) bl=$v ;;
		guest) g=$v ;;
		end) end=1 ;;
		esac
	done <"$TD/ps"
	if ((! end)); then
		rw_row 0 none "This machine" "" unknown d "" "PowerShell gave no full answer in time (SEC_TMO)"
		bad unknown score "PowerShell gave no full answer in time (SEC_TMO)"
		rw_fact bad "$BAD"
		return
	fi
	rw_grp 0 "THIS MACHINE"
	IFS='|' read -r a b c d <<<"$av"
	x=""
	case $a in True) x=1 ;; False) x=0 ;; esac
	((avon)) && x=1
	win_one 3 "$x" "Virus protection" on off "${avp:-Microsoft Defender}"
	if [[ $a == True && $b =~ ^[0-9]{1,6}$ ]]; then win_one 1 "$((b <= 7))" "Virus signatures" "$b days old" "$b days old" "older than a week misses what is going round"; fi
	[[ $a == True && ($c == True || $c == False) ]] && win_one 1 "$([[ $c == True ]] && echo 1 || echo 0)" "Tamper protection" on off "malware cannot switch Defender off"
	win_one 3 "$( ((fwn == 0)) || { [[ -z $fw ]] && echo 1 || echo 0; })" Firewall "on, all profiles" "off: $fw" "the firewall tool switches it on"
	IFS='|' read -r a b <<<"$uac"
	win_one 3 "$([[ -n $a ]] && echo "$((a == 1))")" "User Account Control" on off "programs ask before they change the system"
	[[ $a == 1 && $b == 0 ]] && win_one 2 0 "UAC question" "" never "administrators are never asked: raise the slider"
	IFS='|' read -r a b <<<"$rdp"
	if [[ $a == 0 ]]; then win_one 2 "$([[ $b == 1 ]] && echo 1 || echo 0)" "Remote Desktop" "on, with NLA" "on, without NLA" "without NLA a stranger reaches the login screen"; else win_one 1 "$([[ $a == 1 ]] && echo 1)" "Remote Desktop" off "" "nobody reaches it"; fi
	IFS='|' read -r a b <<<"$smb"
	win_one 2 "$([[ ($a == "" || $a == 4) && $b != 1 ]] && echo 1 || echo 0)" "SMB 1" off on "the protocol WannaCry came through"
	win_one 1 "$([[ $lsa == [12] ]] && echo 1 || echo 0)" "LSA protection" on off "passwords in memory are harder to steal"
	win_one 1 "$([[ -n $sb ]] && echo "$((sb == 1))")" "Secure Boot" on off "nothing starts before Windows"
	case $bl in 1 | 3 | 5) x=1 ;; 2 | 4 | 6) x=0 ;; *) x="" ;; esac
	win_one 2 "$x" "Disk encryption" "on (BitLocker)" off "a stolen laptop shows nothing"
	x=""
	[[ $g == True ]] && x=0
	[[ $g == False ]] && x=1
	win_one 2 "$x" "Guest account" off on "anybody could log in"
	rw_row 1 none Bans "" "Linux only" d "" "fail2ban and CrowdSec"
	rw_row 2 none sshd "" "Linux only" d "" "%PROGRAMDATA%\\ssh\\sshd_config on Windows"
	rw_row 3 none Confinement "" "Linux only" d "" "SELinux and AppArmor"
	rw_row 4 none "File scan" "" "Linux only" d
	rw_row 5 none Audit "" "Linux only" d "" "the logs tool reads the event log"
	sc_end
	rw_fact bad "$BAD"
}
scan_job() { # -> scan lines on stdout
	if [[ -n $FX ]]; then TD=$FX; else
		TD=$(mktemp -d "${TMPDIR:-/tmp}/security.XXXXXX") || return 1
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
	BUSY_MSG="checking this machine…"
	((UI_ACTIVE)) && render # paint before forking
	bg_start scan_job && return 0
	JOB=""
	toast "could not start the scan (no temporary folder)" "$RE"
}

job_collect() { # apply a finished job; 0 when the screen changed
	bg_busy || return 1
	local rc=0 j=$JOB
	bg_poll || rc=$?
	((rc == 1)) && return 1
	JOB=""
	if [[ $j == files ]]; then
		if ((rc == 0)) && files_store "$BG_OUT"; then start_scan "$SCAN_KIND: finished"; else toast "$SCAN_KIND did not finish" "$RE"; fi
	elif ((rc == 0)) && scan_apply <"$BG_OUT"; then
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
sheet_columns() { COLH=(WHAT STATE "" NOTE:60); }
row_cols() { ROWC=("${Y_NOTE[$1]}"); } # item index -> ROWC
build_list() { rw_list; }

prim_label() {
	PRIM=raw
	sel_gi || return 0
	case ${Y_KIND[$GI]} in
	owner) if [[ ${Y_ARG[$GI]} != - ]]; then PRIM="open ${Y_ARG[$GI]}"; fi ;;
	sshd | mysshd) PRIM=edit ;;
	sysctl | mode | ww) PRIM=fix ;;
	ban | csban) PRIM=unban ;;
	jail) PRIM="$([[ ${Y_VAL[$GI]} == on ]] && echo "switch off" || echo "switch on")" ;;
	esac
}

build_details() { # [visible rows]
	local i
	DL=()
	CTA_AT=-1
	if ! sel_gi; then
		if ((! LOADED)); then
			det_head reading
			dl_wrap "$DI" "checking this machine…"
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
	det_head "${Y_KEY[$i]}"
	det_state "${Y_CODE[$i]}" "${Y_VAL[$i]:-unknown}"
	((${#Y_VAL[$i]} > DET_W - 4)) && det_long value "${Y_VAL[$i]}"
	[[ -n ${Y_NOTE[$i]} ]] && dl_wrap "$TX" "${Y_NOTE[$i]}"
	[[ ${Y_KIND[$i]} == sshd && ${Y_X[$i]} != "${Y_VAL[$i]}" ]] && det_long "in use" "${Y_X[$i]}"
	[[ ${Y_KIND[$i]} == match ]] && det_long for "${Y_X[$i]}"
	cta_mark
	prim_label
	dl_cta "${Y_CODE[$i]}" "${Y_VAL[$i]}" "$PRIM"
	case $SHEET in
	0) dl_keys "x|fix this one finding" "O|open the tool that owns it" "v|raw" ;;
	1) dl_keys "i|ban, allow, or a new jail" "d|unban, or take back" "t|jail on / off" "e|limits of a jail" "T|test the settings" "L|the ban log" "U|restore" ;;
	2) dl_keys "x|set the good value" "e|set another value" "d|take our value out" "T|sshd -t" "U|restore" "v|sshd -T" ;;
	3) dl_keys "t|enforcing / permissive, a profile" "v|raw" ;;
	4) dl_keys "R|scan files, AIDE, rkhunter" "x|take the rights away" "A|accept the SUID files" ;;
	5) dl_keys "L|the audit log" "v|raw" ;;
	esac
	det_trim "${1:-0}"
}

sheet_keys() {
	case $SHEET in
	0) KK=("x|fix" "O|open tool" "R|scan files" "v|raw") ;;
	1) KK=("i|ban / allow / jail" "d|unban" "t|on/off" "e|limits" "T|test" "L|log" "U|backups") ;;
	2) KK=("x|fix" "e|edit" "d|take back" "T|test" "U|backups" "v|raw") ;;
	3) KK=("t|enforce / permit" "v|raw") ;;
	4) KK=("R|scan" "x|fix" "A|accept") ;;
	5) KK=("L|log" "v|raw") ;;
	esac
}

sheet_legend() {
	ST_C="  ${GR}●${R}${DI} good  ${R}${YE}●${R}${DI} could be better  ${R}${RE}●${R}${DI} open door${R}"
	ST_P="  ● good  ● could be better  ● open door"
}
sheet_counts() { CNP="$((COUNT - NHEAD)) shown"; }

header_right2() { # cols -> H2 / H2P
	local c=$GR
	if ((! LOADED)); then
		H2P=reading c=$DI
	elif [[ -z $F_score ]]; then
		H2P="no score" c=$DI
	else
		H2P="score $F_score%"
		((F_score < 85)) && c=$YE
		((F_score < SEC_SCORE_MIN)) && c=$RE
		if [[ $F_root == no ]]; then H2P+=" · much needs root"; elif [[ -n $F_unsure ]]; then H2P+=" · incomplete"; fi
		[[ $F_bad == crit* ]] && H2P+=" · ${F_bad#* }" c=$RE
	fi
	((${#H2P} > $1 / 2)) && H2P="${H2P:0:$(($1 / 2 - 1))}…"
	H2="$c$H2P$R"
}

empty_msg() {
	if [[ -n $QUERY ]]; then
		EMSG="nothing matches “${QUERY}” — Esc clears"
	elif ((! LOADED)); then
		EMSG="reading…"
	else EMSG="nothing here"; fi
}

jump_to() { # item index -> JT, the tool that owns the finding
	JT=""
	case ${Y_KIND[$1]} in owner) [[ ${Y_ARG[$1]} == - ]] || JT=${Y_ARG[$1]} ;; sysctl) JT=system ;; esac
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
	if [[ ${3:-} == "$CHMOD_SH" ]]; then
		SHOWN+="chmod $6 $5"
		return
	fi
	for w; do
		case $w in
		"" | *[[:space:]\"\'\$\>\<\|\;\&\*]*) SHOWN+=\'${w//\'/\'\\\'\'}"' " ;;
		*) SHOWN+="$w " ;;
		esac
	done
	SHOWN=${SHOWN% }
}
shq() { SQ=\'${1//\'/\'\\\'\'}\'; } # text -> SQ, single-quoted for sh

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
		"${B}← →${R}${DI} / ${R}${B}1-6${R}      switch the sheet"
		"${B}Enter${R} ${DI}/${R} ${B}o${R}      what the row offers"
		"${B}/${R}              search · ${B}r${R} rescan"
		""
		"${A}fix${R}            ${B}x${R} one finding ${DI}·${R} ${B}O${R} open the owning tool"
		"${A}bans${R}           ${B}i${R} ban, allow, new jail ${DI}·${R} ${B}d${R} unban"
		"${A}switch${R}         ${B}t${R} a jail, SELinux, a profile"
		"${A}sshd${R}           ${B}e${R} edit a value ${DI}·${R} ${B}d${R} take ours out"
		"${A}test${R}           ${B}T${R} sshd -t, fail2ban-client -t"
		"${A}files${R}          ${B}R${R} scan ${DI}·${R} ${B}A${R} accept the SUID files"
		"${A}look${R}           ${B}L${R} ban / audit log ${DI}·${R} ${B}v${R} raw output"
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

# --- Actions --------------------------------------------------------------------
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
put_back() { # saved-file ("" = there was none) target : the file as it was, without a new backup
	if [[ -n $1 ]]; then wf_set "$1" "$2"; else wf_rm "$2"; fi
}
save_of() { # file -> OLD, a copy to go back to ("" = there is no file) ; 1 = no copy could be made
	local t=${TMPF:-}
	OLD=""
	wf_there "$1" || return 0
	wf_get "$1" && wf_new < <(printf '%s' "$WF_OLD") || {
		TMPF=$t
		return 1
	}
	OLD=$TMPF TMPF=$t
}
drop_tmp() {
	[[ -n ${TMPF:-} ]] && rm -f -- "$TMPF"
	[[ -n ${OLD:-} ]] && rm -f -- "$OLD"
	TMPF="" OLD=""
}

# --- sshd: is there still a way in? -------------------------------------------------
# The account that logged in here. A login keeps its number through su and sudo.
me() { # -> ME
	local n="" a
	rw_rd /proc/self/loginuid
	if [[ $V =~ ^[0-9]+$ && $V != 4294967295 ]]; then
		n=$({ getent passwd "$V" || awk -F: -v u="$V" '$3 == u' /etc/passwd; } 2>/dev/null)
		n=${n%%:*}
	fi
	ME=${n:-${SUDO_USER:-}}
	[[ -n $ME ]] || ME=$(id -un)
}

# As root: the key files of an account with the modes StrictModes looks at.
# shellcheck disable=SC2016
KEY_SH='home=$1; shift
for f; do
	[ -f "$f" ] || continue
	echo "F|$f"; p=$f
	while :; do ls -ldLn "$p" | sed "s/^/M|/"; [ "$p" = "$home" ] && break; case $p in /*/*) p=${p%/*} ;; *) break ;; esac; done
	sed "s/^/K|/" "$f"; echo
done'

from_ok() { # from= pattern list : 0 when this session's address fits
	local IFS=, p a=${NT_SSH_FROM#::ffff:}
	[[ -n $a ]] || return "${NT_SX:-0}" # nothing at the console; over SSH from an unknown place it does not count
	set -f
	for p in $1; do # an exception counts wherever it stands
		[[ $p == !* ]] || continue
		p=${p#!}
		# shellcheck disable=SC2053
		if [[ $a == $p ]] || nt_in_net "$a" "$p"; then
			set +f
			return 1
		fi
	done
	for p in $1; do
		# shellcheck disable=SC2053
		if [[ $a == $p ]] || nt_in_net "$a" "$p"; then
			set +f
			return 0
		fi
	done
	set +f
	return 1
}

key_in() { # user home uid strict files… : 0 = a key opens the account ; WHY
	local home=$2 uid=$3 strict=$4 u=$1 l ok=0 m w f t
	local -a fs=()
	shift 4
	for f; do
		[[ $f == none ]] && continue
		f=${f//%%/$'\001'} f=${f//%h/$home} f=${f//%u/$u} f=${f//%U/$uid} f=${f//$'\001'/%}
		[[ $f == /* ]] || f=$home/$f
		fs+=("$f")
	done
	WHY="$u has no key in ${fs[*]:-any file}"
	((${#fs[@]})) || return 1
	while IFS= read -r l; do
		case $l in
		"F|"*) ok=1 f=${l#F|} ;;
		"M|"*)
			read -r m _ w _ <<<"${l#M|}"
			[[ $strict == yes ]] || continue
			[[ ($w == 0 || $w == "$uid") && ${m:5:1}${m:8:1} != *w* ]] || ok=0 WHY="sshd ignores $f: others can write it or a folder above it"
			;;
		"K|"*)
			l=${l#K|}
			((ok)) && [[ -n ${l//[[:space:]]/} && ${l#"${l%%[![:space:]]*}"} != \#* ]] || continue
			sk_ksplit "$l"
			[[ -n $KT && ${#KB} -ge 40 && $KT != ssh-dss ]] || continue
			t=$(printf %s "${KO//\\\"/}" | tr '[:upper:]' '[:lower:]')
			if [[ ,$t == *,command=* || ,$t, == *,cert-authority,* || ,$t, == *,no-pty,* || ,$t, == *,restrict,* ]]; then
				WHY="the key in $f may only run one command"
			elif [[ $t =~ from=\"([^\"]*)\" ]] && ! from_ok "${BASH_REMATCH[1]}"; then
				WHY="the key in $f does not count from your address"
			elif [[ $t =~ expiry-time=\"([0-9]{8}) ]] && ((10#${BASH_REMATCH[1]} <= 10#$(date +%Y%m%d))); then
				WHY="the key in $f has expired"
			else
				WHY="$KT in $f"
				return 0
			fi
			;;
		esac
	done < <(as_root sh -c "$KEY_SH" sh "$home" "${fs[@]}" 2>/dev/null)
	return 1
}

in_list() { # word list… : an sshd pattern list ; 0 fits
	local w=$1 p h a=${NT_SSH_FROM#::ffff:} rc=1
	shift
	set -f
	for p in $*; do
		h=""
		[[ $p == *@* ]] && h=${p##*@} p=${p%@*}
		if [[ -n $h ]]; then # user@host: only from there
			# shellcheck disable=SC2053
			[[ -n $a ]] && { [[ $a == $h ]] || nt_in_net "$a" "$h"; } || continue
		fi
		# shellcheck disable=SC2053
		if [[ $p == !* && $w == ${p#!} ]]; then rc=1 && break; elif [[ $w == $p ]]; then rc=0; fi
	done
	set +f
	return $rc
}

way_in() { # [sshd options…] : 0 = the account of this session can log in again, 2 = nobody can tell ; WHY
	local k v home uid pw=0 key=0 kbd=0 pwa="" kbda="" pka="" prl="" akf="" strict=yes am=any au="" ag="" du="" dg="" pam="" cmd="" g l ok a out
	me
	nt_ssh_session
	if [[ -z $NT_SSH_FROM && ${NT_SX:-0} == 1 ]]; then # "Match Address" would be judged for the wrong place
		WHY="you came in over SSH, but sudo hides from where: start the toolbox without sudo, it asks for it when needed"
		return 2
	fi
	a=${NT_SSH_FROM:-127.0.0.1}
	l=$({ getent passwd "$ME" || grep "^$ME:" /etc/passwd; } 2>/dev/null)
	IFS=: read -r _ _ uid _ _ home _ <<<"$l"
	[[ -n $home ]] || {
		WHY="the account $ME was not found"
		return 1
	}
	out=$(as_root sshd -T "$@" -C "user=$ME,host=$a,addr=$a,laddr=${NT_SSH_LADDR:-127.0.0.1},lport=${NT_SSH_PORT:-22}" 2>&1) || {
		WHY="sshd refuses it: ${out%%$'\n'*}"
		return 1
	}
	while read -r k v; do
		case $k in
		pubkeyauthentication) pka=$v ;;
		passwordauthentication) pwa=$v ;;
		kbdinteractiveauthentication | challengeresponseauthentication) kbda=$v ;;
		permitrootlogin) prl=$v ;;
		authorizedkeysfile) akf=$v ;;
		authorizedkeyscommand) cmd=$v ;;
		strictmodes) strict=$v ;;
		usepam) pam=$v ;;
		authenticationmethods) am=$v ;;
		allowusers) au+=" $v" ;;
		allowgroups) ag+=" $v" ;;
		denyusers) du+=" $v" ;;
		denygroups) dg+=" $v" ;;
		esac
	done <<<"$out"
	g=$(id -Gn "$ME" 2>/dev/null)
	if [[ -n $du ]] && in_list "$ME" "$du"; then WHY="DenyUsers names $ME" && return 1; fi
	if [[ -n $au ]] && ! in_list "$ME" "$au"; then WHY="AllowUsers does not name $ME" && return 1; fi
	for l in $g; do if [[ -n $dg ]] && in_list "$l" "$dg"; then WHY="DenyGroups names $l" && return 1; fi; done
	if [[ -n $ag ]]; then
		ok=0
		for l in $g; do in_list "$l" "$ag" && ok=1; done
		((ok)) || { WHY="AllowGroups names no group of $ME" && return 1; }
	fi
	if [[ $uid == 0 && ($prl == no || $prl == forced*) ]]; then WHY="root could not log in, and this session is root's" && return 1; fi
	# shellcheck disable=SC2086
	if [[ $pka == yes ]] && { set -f && key_in "$ME" "$home" "$uid" "$strict" $akf; }; then key=1; fi
	set +f
	((key)) || [[ $pka == yes ]] || WHY="keys are switched off"
	[[ -n $cmd && $cmd != none ]] && WHY+=" (keys from AuthorizedKeysCommand cannot be checked here)"
	l=$(as_root awk -F: -v u="$ME" '$1 == u { if ($2 != "" && $2 !~ /^[!*]/) print "yes" }' /etc/shadow 2>/dev/null)
	if [[ $l == yes && ! ($uid == 0 && $prl != yes) ]]; then
		[[ $pwa == yes ]] && pw=1
		[[ $kbda == yes && $pam == yes ]] && kbd=1
	fi
	if [[ $am == any ]]; then
		((key || pw || kbd)) && return 0
	else
		for l in $am; do # one list of methods must work as a whole
			ok=1
			for k in ${l//,/ }; do
				case ${k%%:*} in publickey) ((key)) || ok=0 ;; password) ((pw)) || ok=0 ;; keyboard-interactive) ((kbd)) || ok=0 ;; *) ok=0 ;; esac
			done
			((ok)) && return 0
		done
	fi
	WHY="$ME could not log in again: $WHY"
	return 1
}

# Existing sessions stay when sshd reads its settings again; a wrong file only
# shows at the next login.
# shellcheck disable=SC2016
RELOAD_SH='if [ -d /run/systemd/system ]; then for u in ssh sshd; do if systemctl is-active -q $u; then systemctl reload $u; exit; fi; done; fi
for f in /run/sshd.pid /var/run/sshd.pid; do p=$(cat $f 2>/dev/null) || continue; case $(cat /proc/$p/comm 2>/dev/null) in sshd*) kill -HUP $p; exit ;; esac; done
for f in /proc/[0-9]*; do
	[ "$(cat $f/comm 2>/dev/null)" = sshd ] || continue
	p=$(sed "s/.*) //" $f/stat | cut -d" " -f2)
	case $(cat /proc/$p/comm 2>/dev/null) in sshd*) ;; *) kill -HUP ${f#/proc/}; exit ;; esac
done
echo "sshd does not run now: it reads the file when it starts"'

sshd_with() { # key value ("" = without it) : our file with that line -> TMPF
	local l k _v done=0
	wf_get "$SSHD_FILE" || return 1
	wf_new < <(
		if [[ -n $WF_OLD ]]; then
			shopt -s nocasematch # sshd does not care either
			printf '%s' "$WF_OLD" | while IFS= read -r l || [[ -n $l ]]; do
				read -r k _v <<<"$l"
				[[ $k == "$1" ]] || printf '%s\n' "$l"
			done
		else printf '# sshd settings made with the toolbox (security tool). sshd takes the first value it\n# reads, so this file comes before the others. Checked with: sshd -T\n'; fi
		[[ -n $2 ]] && printf '%s %s\n' "$1" "$2"
		:
	)
}

put_sshd() { # question label [key [value]] : TMPF becomes our file, with the undo timer
	local st q rest got f
	local was=0 rc=0 # nobody is shut out by a change when there was no way in before
	way_in || rc=$?
	# "Cannot tell" is not "no way in": what may decide about logins is left alone then.
	if ((rc == 2)) && { [[ -z ${3:-} ]] || is_login "$3"; }; then
		drop_tmp
		cli_done 1
		term_close "refused: $WHY" "$RE"
		return 1
	fi
	if ((rc == 0)) || { [[ -n ${4:-} ]] && is_login "$3"; }; then was=1; fi
	save_of "$SSHD_FILE" || {
		drop_tmp
		term_close "nothing changed" "$RE"
		return 1
	}
	wf_diff "${OLD:-/dev/null}" "$TMPF"
	printf '  Your open sessions stay. The change undoes itself after %s s unless you keep it.\n\n' "$SEC_ROLLBACK"
	if ! confirm_yes "  $1 [y/N] "; then
		drop_tmp
		term_close "unchanged"
		return 1
	fi
	if [[ $GATE == "" ]]; then
		for f in "$STATE_DIR"/rollback-*.sh; do # of timers that are over
			f=${f%.sh}
			[[ -e $f.sh && ! -e $f.token ]] && rm -f -- "$f.sh" "$f.conf" "$f.at"
		done
		wf_stamp
		st=$STAMP
		if [[ -n $OLD ]]; then
			mkdir -p "$STATE_DIR" && cat -- "$OLD" >"$STATE_DIR/rollback-$st.conf" || {
				drop_tmp
				term_close "no copy of $SSHD_FILE could be made: nothing changed" "$RE"
				return 1
			}
			shq "$STATE_DIR/rollback-$st.conf"
			rest="cat $SQ >$SSHD_FILE || exit 1"
		else rest="rm -f $SSHD_FILE || exit 1"; fi
		shq "$RELOAD_SH"
		q=$SQ
		if un_pending || ! un_arm "$rest"$'\n'"sh -c $q" "$st"; then
			drop_tmp
			term_close "nothing changed: no undo timer could be started, or another change still waits for its answer" "$RE"
			return 1
		fi
	fi
	local err=""
	if ! wf_put "$TMPF" "$SSHD_FILE"; then
		err="$SSHD_FILE was not written"
	elif [[ $GATE == "" ]]; then
		if ! run_shown as_root sshd -t; then
			err="sshd refuses it"
		else
			if [[ -n ${4:-} ]]; then # does our value win?
				got=$(as_root sh -c "$SSHD_T_SH" 2>/dev/null | awk -v k="$3" '$1 == k { sub(/^[^ ]+ /, ""); print; exit }')
				[[ $got == without-password ]] && got=prohibit-password
				if [[ $4 == -* ]]; then
					ssh_judge "$3" "$got"
					[[ $JC == g ]] || err="$3 still has $JB: another line sets it first"
				elif [[ $4 == [+^]* ]]; then
					for f in $(printf %s "${4#?}" | tr , ' '); do [[ ,$got, == *",$f,"* ]] || err="$3 has no $f: another line sets it first"; done
				elif [[ $got != "$4" ]]; then err="$3 is still $got: sshd_config sets it before it reads sshd_config.d"; fi
			fi
			[[ -n $err ]] || ((! was)) || way_in || err=$WHY
		fi
	fi
	drop_tmp
	if [[ -n $err ]]; then
		printf '\n  %s✖ %s%s\n' "$RE" "$err" "$R"
		cli_done 1
		if un_now; then term_close "nothing changed: $err" "$RE"; else term_close "$err, and the undo failed: look at $SSHD_FILE" "$RE"; fi
		return 1
	fi
	run_shown as_root sh -c "$RELOAD_SH"
	if ((UN_ON)); then
		if ((RC)); then
			cli_done 1
			if un_now; then term_close "sshd did not read its settings again: undone" "$RE"; else term_close "the undo failed: look at $SSHD_FILE" "$RE"; fi
			return 1
		fi
		printf '\n  %sThis session proves nothing, it stays open either way: log in from a second terminal now.%s\n' "$YE" "$R"
		un_keep "$2"
	else term_close "$2" "$GR"; fi
}

is_login() { [[ $1 == permitrootlogin || $1 == *authentication ]]; } # sshd value : it decides who gets in

can_sshd() { # 0 = sshd is here and reads our folder
	local why=""
	need_linux "sshd settings" || return 1
	un_waits && return 1
	if [[ ! -e $SSHD_CONF ]] || ! command -v sshd >/dev/null 2>&1; then
		why="no sshd on this machine"
	elif ! as_root grep -qiE '^[[:space:]]*include[[:space:]=]+"?(/etc/ssh/)?sshd_config\.d/\*\.conf' "$SSHD_CONF"; then
		why="sshd_config has no line \"Include /etc/ssh/sshd_config.d/*.conf\": edit it by hand"
	else return 0; fi
	toast "$why" "$YE"
	cli_done 1
	return 1
}
f_sshd() { sshd_ok "$key" "$val" || { form_bad val "$SW" && return 1; }; }
sshd_ok() { # key value : 1 = not set here ; SW
	SW=""
	ssh_judge "$1" "$2" || {
		SW="$1 is not in the list this tool sets"
		return 1
	}
	case $1 in port | allowusers | allowgroups | usepam) SW="$1 is edited by hand: a mistake there shuts everybody out" && return 1 ;; esac
	[[ $2 =~ ^[-+^]?[A-Za-z0-9@.,*_:/-]+$ ]] || SW="one word"
	case $JR in
	le) [[ $2 =~ ^[1-9][0-9]{0,4}$ ]] || SW="a number" ;;
	in) case $1:$2 in permitrootlogin:prohibit-password | permitrootlogin:forced-commands-only | *:yes | *:no) ;; ignorerhosts:shosts-only) ;; *) SW="yes or no$([[ $1 == permitrootlogin ]] && echo ", or prohibit-password")" ;; esac ;;
	esac
	[[ -z $SW ]]
}

do_sshd() { # key [value] : x with the good value, e with a form, or the verb
	local key val=${2:-} cur="" i
	key=$(printf %s "$1" | tr '[:upper:]' '[:lower:]')
	can_sshd || return
	if [[ -n $val ]] && ! sshd_ok "$key" "$val"; then
		cli_bad "$SW" || toast "$SW" "$YE"
		return
	fi
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == sshd && ${Y_ARG[$i]} == "$key" ]] && ((Y_SH[i] == 2)) && cur=${Y_X[$i]}; done
	term_open "sshd — $key"
	if [[ -z $val ]]; then
		ssh_judge "$key" "$cur" || :
		val=$cur
		if [[ $val == without-password ]]; then val=prohibit-password; fi
		form_new
		case $JR in
		in) form_add val "value" pick "$val" "$JY" "$([[ $key == permitrootlogin ]] && echo 'prohibit-password|no|yes' || echo 'yes|no')" ;;
		*) form_add val "value" text "$val" "$JY" ;;
		esac
		form_note "It goes to $SSHD_FILE. Your open sessions stay, and it undoes itself after ${SEC_ROLLBACK} s unless you keep it."
		form_run Next f_sshd || {
			term_close "unchanged"
			return
		}
	fi
	if [[ $cur == "$val" || ($cur == without-password && $val == prohibit-password) ]]; then
		if ((CLI_ON)); then cli_same "$key is $val already"; else term_close "$key is $val already"; fi
		return
	fi
	# Asked before anything is written: with this value, can you come back?
	if ! way_in -o "$key=$val"; then
		i=$WHY
		if [[ $i == "sshd refuses it"* ]] || is_login "$key" || way_in; then
			cli_done 1
			term_close "refused: $i" "$RE"
			return
		fi
	fi
	printf '  %s: %s → %s%s%s\n' "$key" "${cur:-unknown}" "$B" "$val" "$R"
	sshd_with "$key" "$val" || {
		term_close "nothing changed" "$RE"
		return
	}
	put_sshd "Set it?" "$key is $val" "$key" "$val"
}

do_unsshd() { # key : take a value out of our file
	local key
	key=$(printf %s "$1" | tr '[:upper:]' '[:lower:]')
	can_sshd || return
	if ! as_root grep -qi "^$key[[:space:]]" "$SSHD_FILE" 2>/dev/null; then
		cli_same "$key is not in $SSHD_FILE"
		return
	fi
	term_open "sshd — take back $key"
	sshd_with "$key" "" || {
		term_close "nothing changed" "$RE"
		return
	}
	put_sshd "Take it out? The value of the other files counts again." "$key is taken back" "$key"
}

# --- Bans -------------------------------------------------------------------------
ban_name() { [[ $1 =~ ^[A-Za-z0-9_][A-Za-z0-9_-]{0,60}$ ]]; }
addr_ok() { # address[/prefix] : 1 = no address ; SW
	local p=""
	SW="\"$1\" is no address: 203.0.113.7, 203.0.113.0/24 or 2001:db8::7"
	[[ $1 == */* ]] && p=${1#*/}
	[[ $1 != */* || $p =~ ^[0-9]{1,3}$ ]] || return 1
	if nt_ip4 "${1%/*}"; then ((10#${p:-32} <= 32)) || return 1; else nt_ip6 "${1%/*}" && ((10#${p:-128} <= 128)) && [[ $1 != *%* ]] || return 1; fi
	SW=""
}
rooted() { # 0 = the bans and jails were read as root; asks for the password once and reads again
	[[ $F_root == no || $F_f2b != 1 ]] || return 0
	command -v fail2ban-client >/dev/null 2>&1 || command -v cscli >/dev/null 2>&1 || return 0
	if [[ $F_root == no ]]; then as_root true && scan_now && build_list; fi
	[[ $F_root != no ]] && { [[ $F_f2b == 1 ]] || ! command -v fail2ban-client >/dev/null 2>&1; } && return 0
	cli_done 1
	toast "the bans could not be read as root, so nothing was changed" "$RE"
	return 1
}
overlap() { nt_in_net "$1" "$2" || nt_in_net "$2" "$1"; }
ban_ok() { # address : 0 = it may be banned ; SW, why not
	local a=$1 i from p=${1#*/}
	addr_ok "$a" || return 1
	nt_ssh_session
	from=${NT_SSH_FROM#::ffff:} from=${from%%%*}
	if [[ $a == */* ]]; then
		if nt_ip4 "${a%/*}"; then ((10#$p >= 8)) || SW="$a is far too much of the internet"; else ((10#$p >= 19)) || SW="$a is far too much of the internet"; fi
		[[ -z $SW ]] || return 1
	fi
	if [[ -z $from && ${NT_SX:-0} == 1 ]]; then
		SW="you came in over SSH, but sudo hides from where: start the toolbox without sudo, it asks for it when needed"
	elif [[ -n $from ]] && { overlap "$a" "$from" || overlap "$a" "::ffff:$from"; }; then
		SW="$a is where you are logged in from ($from)"
	elif overlap "$a" 127.0.0.0/8 || overlap "$a" ::1; then
		SW="$a is this machine itself"
	else
		for i in $NT_SSH_LADDR $(nt_addrs); do overlap "$a" "${i#::ffff:}" && SW="$a is this machine itself ($i)"; done
		[[ -z $SW ]] || return 1
		for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
			[[ ${Y_KIND[$i]} == allow ]] || continue
			[[ ${Y_ARG[$i]} == "$a" ]] || overlap "$a" "${Y_ARG[$i]}" || continue
			SW="$a is on the list of addresses that are never banned (${Y_ARG[$i]})"
			break
		done
	fi
	[[ -z $SW ]]
}
jails() { # -> JL, the jails that run, separated by |
	local i
	JL=""
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == jail && ${Y_VAL[$i]} == on ]] && JL+="${JL:+|}${Y_ARG[$i]}"; done
	return 0
}
has_cs() { command -v cscli >/dev/null 2>&1; }

do_ban() { # address [jail]
	local a=$1 j=${2:-} i who
	need_linux bans || return
	rooted || return
	if ! ban_ok "$a"; then
		cli_done 1
		toast "not banned: $SW" "$RE"
		return
	fi
	jails
	if [[ -n $j ]] && [[ "|$JL|" != *"|$j|"* ]]; then
		cli_bad "\"$j\" is no jail that runs here (${JL:-none does})" || toast "$j does not run" "$YE"
		return
	fi
	if [[ -z $j && -n $JL ]]; then
		j=${JL%%|*}
		[[ "|$JL|" == *"|sshd|"* ]] && j=sshd
	fi
	if [[ -z $j ]] && ! has_cs; then
		cli_done 1
		toast "no fail2ban jail runs and CrowdSec is not here: the firewall tool can block $a" "$YE"
		return
	fi
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == ban && ${Y_ARG[$i]} == "$a" && ${Y_X[$i]} == "$j" ]] || [[ -z $j && ${Y_KIND[$i]} == csban && ${Y_ARG[$i]} == "$a" ]] || continue
		cli_same "$a is banned already"
		return
	done
	term_open "Ban $a"
	who=$(who 2>/dev/null | sed -n 's/.*(\([0-9a-fA-F.:]*\)).*/\1/p' | while read -r i; do overlap "$a" "$i" && echo "$i"; done | sort -u | tr '\n' ' ')
	if [[ -n $who ]]; then
		printf '  %sSomebody is logged in from there now: %s%s\n' "$YE" "$who" "$R"
		if ! confirm_extra "  Shut them out? [y/N] "; then
			cli_done 1
			term_close "not banned: somebody is logged in from there" "$YE"
			return
		fi
	fi
	if ! confirm_yes "  Ban $a $([[ -n $j ]] && echo "in the jail $j" || echo "with CrowdSec, for 24 hours")? [y/N] "; then
		term_close "unchanged"
		return
	fi
	if [[ -n $j ]]; then
		run_shown as_root fail2ban-client set "$j" banip "$a"
	elif [[ $a == */* ]]; then
		run_shown as_root cscli decisions add --range "$a" --duration 24h --reason "by hand (toolbox)"
	else run_shown as_root cscli decisions add --ip "$a" --duration 24h --reason "by hand (toolbox)"; fi
	if ((RC)); then term_close "$a was not banned" "$RE"; else term_close "$a is banned" "$GR"; fi
}

do_unban() { # address
	local a=$1 i f=0 c=0 bad=0
	need_linux bans || return
	addr_ok "$a" || {
		cli_bad "$SW" || toast "$SW" "$YE"
		return
	}
	rooted || return
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do
		[[ ${Y_KIND[$i]} == *ban ]] || continue
		# The same address can be written in several ways.
		[[ ${Y_ARG[$i]} == "$a" ]] || { nt_in_net "$a" "${Y_ARG[$i]}" && nt_in_net "${Y_ARG[$i]}" "$a"; } || continue
		a=${Y_ARG[$i]}
		case ${Y_KIND[$i]} in ban) f=1 ;; csban) c=1 ;; esac
	done
	if ((!f && !c)); then
		cli_same "$a is not banned"
		return
	fi
	term_open "Unban $a"
	if ! confirm_yes "  Let $a in again? [y/N] "; then
		term_close "unchanged"
		return
	fi
	if ((f)); then run_shown as_root fail2ban-client unban "$a" || bad=1; fi
	if ((c)); then run_shown as_root cscli decisions delete "$([[ $a == */* ]] && echo --range || echo --ip)" "$a" || bad=1; fi
	if ((bad)); then term_close "$a is still banned" "$RE"; else term_close "$a is no longer banned" "$GR"; fi
}

jail_with() { # section [key=value…] : JAIL_FILE with these keys there ("key=" = without it; no key = without the section) -> TMPF
	local sec=$1 l k in=0 hit=0 x n
	shift
	n=$#
	new_keys() { for x; do [[ -n ${x#*=} ]] && printf '%s = %s\n' "${x%%=*}" "${x#*=}"; done; }
	wf_get "$JAIL_FILE" || return 1
	wf_new < <(
		if [[ -n $WF_OLD ]]; then
			while IFS= read -r l || [[ -n $l ]]; do
				if [[ $l == "["*"]"* ]]; then
					in=0
					if [[ $l == "[$sec]"* ]]; then
						in=1 hit=1
						((n)) || continue
						printf '%s\n' "$l"
						new_keys "$@"
						continue
					fi
				elif ((in)); then
					((n)) || continue
					k=${l%%=*} k=${k//[[:space:]]/}
					for x; do [[ $l == *=* && $k == "${x%%=*}" ]] && continue 2; done
				fi
				printf '%s\n' "$l"
			done < <(printf '%s' "$WF_OLD")
		else printf '# fail2ban settings made with the toolbox (security tool); read after jail.local.\n'; fi
		if ((n && !hit)); then
			printf '\n[%s]\n' "$sec"
			new_keys "$@"
		fi
		:
	)
}

# fail2ban reads the new file in a copy of its folder before anything is asked, so a
# jail without a log is named with the place that was looked at: J|jail|glob. fail2ban
# stops at the first such jail, so the last glob it missed is that jail's; earlier ones
# may belong to a jail that has another log. A copy that cannot be made says nothing,
# and the test after the writing still decides.
# shellcheck disable=SC2016
TRY_SH='d=$(mktemp -d "${TMPDIR:-/tmp}/toolbox-f2b.XXXXXX") || exit 0
trap '\''rm -rf "$d"'\'' EXIT
trap '\''exit 1'\'' HUP INT TERM
cp -R /etc/fail2ban/. "$d" 2>/dev/null && mkdir -p "$d/jail.d" && cat "$1" >"$d/jail.d/${2##*/}" || exit 0
fail2ban-client -c "$d" -t -vv 2>&1 | awk '\''
/No file\(s\) found for glob / { sub(/.*No file\(s\) found for glob /, ""); g = $0 }
/Have not found any log file for / { sub(/.*Have not found any log file for /, ""); sub(/ jail.*/, ""); print "J|" $0 "|" g; exit }'\'
try_jail() { # 1 = a jail has no log to read: said, nothing is asked
	local k j g
	[[ $GATE == "" ]] || return 0 # a dry run copies nothing as root
	IFS='|' read -r k j g <<<"$(as_root sh -c "$TRY_SH" sh "$TMPF" "$JAIL_FILE" 2>/dev/null)" # waits until the copy is gone
	[[ $k == J ]] || return 0
	printf '\n  %s✖ fail2ban finds no log for the jail %s%s.%s\n' "$RE" "$j" "${g:+ (it looked at $g)}" "$R"
	printf '  Is the program that writes it installed here? When its log is elsewhere, give the\n  path: the field "log" of the jail, or jail-on %s LOGPATH.\n' "$j"
	cli_done 1
	drop_tmp
	term_close "nothing changed: the jail $j has no log to read" "$RE"
	return 1
}

put_jail() { # question label [jail on|off] : TMPF becomes our file; tested, reloaded, looked at — or taken back
	local err="" i
	save_of "$JAIL_FILE" || {
		drop_tmp
		term_close "nothing changed" "$RE"
		return 1
	}
	if [[ -n $OLD ]] && cmp -s "$OLD" "$TMPF"; then
		drop_tmp
		if ((CLI_ON)); then cli_same "$2 already"; else term_close "$2 already"; fi
		return 0
	fi
	try_jail || return 1
	wf_diff "${OLD:-/dev/null}" "$TMPF"
	if ! confirm_yes "  $1 [y/N] "; then
		drop_tmp
		term_close "unchanged"
		return 1
	fi
	if ! wf_put "$TMPF" "$JAIL_FILE"; then
		err="$JAIL_FILE was not written"
	elif ! run_shown as_root fail2ban-client -t; then
		err="fail2ban refuses it"
	elif ! run_shown as_root fail2ban-client reload; then
		err="fail2ban did not take it"
	elif [[ $GATE == "" && -n ${3:-} ]]; then
		for ((i = 0; i < 5; i++)); do # a jail that cannot start is skipped without an error
			if as_root fail2ban-client status "$3" >/dev/null 2>&1; then err=""; else err=1; fi
			[[ $4 == off ]] && if [[ -n $err ]]; then err=""; else err=1; fi
			[[ -z $err ]] && break
			sleep 1
		done
		[[ -z $err ]] || err="the jail $3 $([[ $4 == on ]] && echo "does not start (its log may be missing)" || echo "still runs")"
	fi
	if [[ -n $err ]]; then
		printf '\n  %s✖ %s, so the old file comes back.%s\n' "$RE" "$err" "$R"
		cli_done 1
		if put_back "$OLD" "$JAIL_FILE"; then
			run_shown as_root fail2ban-client reload
			term_close "nothing changed: $err" "$RE"
		else term_close "$err, and $JAIL_FILE could not be put back: look at it" "$RE"; fi
		drop_tmp
		return 1
	fi
	drop_tmp
	term_close "$2" "$GR"
}

can_jail() { # 0 = fail2ban is here and runs
	need_linux jails || return 1
	if ! command -v fail2ban-client >/dev/null 2>&1; then
		toast "fail2ban is not installed" "$YE"
	elif ! rooted; then
		return 1
	elif ! as_root fail2ban-client ping >/dev/null 2>&1; then
		toast "fail2ban does not run: start it in the services tool" "$YE"
	else return 0; fi
	cli_done 1
	return 1
}

allow_now() { # -> AL, what our file allows, or else what the running jails do ; 1 = not known, so it must not be replaced
	local l i in=0
	AL=""
	wf_get "$JAIL_FILE" || return 1
	if [[ -n $WF_OLD ]]; then
		while IFS= read -r l; do
			case $l in "[DEFAULT]"*) in=1 ;; "["*) in=0 ;; ignoreip*=*) ((in)) && AL=${l#*=} ;; esac
		done < <(printf '%s' "$WF_OLD")
	fi
	AL=${AL# }
	[[ -n $AL ]] || for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == allow ]] && AL+="${AL:+ }${Y_ARG[$i]}"; done
	[[ -n $AL ]] && return 0
	jails
	[[ -n $JL ]] && return 0 # they run, and allow nobody
	cli_done 1
	toast "no jail runs, so the list in use is not known: switch one on first" "$YE"
	return 1
}
do_allow() { # address
	local a=$1 i n=0
	addr_ok "$a" || {
		cli_bad "$SW" || toast "$SW" "$YE"
		return
	}
	can_jail || return
	allow_now || return
	if [[ " $AL " == *" $a "* ]]; then
		cli_same "$a is never banned already"
		return
	fi
	term_open "Never ban $a"
	jail_with DEFAULT "ignoreip=${AL:+$AL }$a" || {
		term_close "nothing changed" "$RE"
		return
	}
	put_jail "Write it?" "$a is never banned" || return
	[[ $GATE == "" ]] || return
	jails
	for i in ${JL//|/ }; do as_root fail2ban-client get "$i" ignoreip 2>/dev/null | grep -qF -- "$a" || n=$i; done
	[[ $n == 0 ]] || toast "$a is allowed, but the jail $n has a list of its own: add it there by hand" "$YE"
}
do_unallow() { # address
	local a=$1 x out=""
	can_jail || return
	allow_now || return
	if [[ " $AL " != *" $a "* ]] || ! as_root grep -qF "ignoreip" "$JAIL_FILE" 2>/dev/null; then
		if [[ " $AL " == *" $a "* ]]; then
			cli_done 1
			toast "$a is allowed by another file, not by $JAIL_FILE" "$YE"
		else cli_same "$a is not on the list"; fi
		return
	fi
	for x in $AL; do [[ $x == "$a" ]] || out+="${out:+ }$x"; done
	term_open "Take $a off the list"
	jail_with DEFAULT "ignoreip=$out" || {
		term_close "nothing changed" "$RE"
		return
	}
	put_jail "It can be banned again. Write it?" "$a is off the list"
}

do_jail() { # name on|off [key=value…]
	local j=$1 w=$2 i st="" note="$JAIL_FILE"
	shift 2
	if ! ban_name "$j" || [[ $j == DEFAULT || $j == INCLUDES ]]; then
		cli_bad "\"$j\" is no jail" || toast "\"$j\" is no jail" "$YE"
		return
	fi
	can_jail || return
	if ! as_root grep -rqsE "^\[$j\]" /etc/fail2ban --include='*.conf' --include='*.local' 2>/dev/null; then
		cli_bad "fail2ban knows no jail \"$j\"" || toast "fail2ban knows no jail \"$j\"" "$YE"
		return
	fi
	for ((i = 0; i < ${#Y_KIND[@]}; i++)); do [[ ${Y_KIND[$i]} == jail && ${Y_ARG[$i]} == "$j" ]] && st=${Y_VAL[$i]}; done
	if [[ $w == off && $st != on ]] || [[ $w == on && $st == on && $# == 0 ]]; then
		cli_same "the jail $j is $w already"
		return
	fi
	term_open "Jail $j $w"
	if [[ $w == on ]]; then
		nt_ssh_session
		[[ -n $NT_SSH_FROM ]] && printf '  You are logged in from %s. If you mistype passwords often, allow it first (i, never ban).\n' "$NT_SSH_FROM"
		# Machines without a log file for sshd keep it in the journal.
		[[ $j == sshd && " $* " != *" logpath="* && ! -e /var/log/auth.log && ! -e /var/log/secure ]] && command -v journalctl >/dev/null 2>&1 && set -- "$@" backend=systemd
	else printf '  %sNobody is banned by it any more, and its bans end.%s\n' "$YE" "$R"; fi
	jail_with "$j" "enabled=$([[ $w == on ]] && echo true || echo false)" "$@" || {
		term_close "nothing changed" "$RE"
		return
	}
	put_jail "Write it to $note?" "the jail $j is $w" "$j" "$w"
}
do_unjail() { # name : our section goes, the other files count again
	can_jail || return
	if ! as_root grep -qF "[$1]" "$JAIL_FILE" 2>/dev/null; then
		toast "the toolbox did not write $1: t switches it off" "$YE"
		return
	fi
	term_open "Take back the settings of $1"
	jail_with "$1" || {
		term_close "nothing changed" "$RE"
		return
	}
	put_jail "Take the section out? What the other files say counts again." "the toolbox no longer changes $1"
}

f_time() { [[ -z $1 || $1 =~ ^[1-9][0-9]{0,8}[smhdw]?$ ]]; }
log_ok() { [[ -z $1 || $1 =~ ^/[A-Za-z0-9_.@+*?/-]*$ ]]; } # one path or glob, nothing a config file reads as more
LOG_SW="a full path such as /srv/nginx/logs/error.log (* and ? may stand in it, spaces may not)"
f_jail() {
	[[ -z $tries || $tries =~ ^[1-9][0-9]{0,3}$ ]] || { form_bad tries "a number" && return 1; }
	f_time "$within" || { form_bad within "seconds, or 10m, 1h, 1d" && return 1; }
	f_time "$ban" || { form_bad ban "seconds, or 10m, 1h, 1w" && return 1; }
	log_ok "$log" || { form_bad log "$LOG_SW" && return 1; }
}
do_newjail() { # [name] : i with a preset, e with the jail's name
	local jail=${1:-} tries="" within="" ban="" log=""
	can_jail || return
	term_open "$([[ -n $jail ]] && echo "Limits of $jail" || echo "New jail")"
	form_new
	[[ -n $jail ]] || form_add jail "watch" pick sshd "sshd logins, web logins, scans for holes, or those banned again and again" "sshd|nginx-http-auth|nginx-botsearch|recidive"
	form_add tries "failures" text "" "empty = what fail2ban has for it (often 5)"
	form_add within "within" text "" "10m, 1h; empty = its own"
	form_add ban "ban for" text "" "1h, 1d, 1w; empty = its own"
	form_add log "log" text "" "empty = its own; a path when the log is elsewhere (nginx in Docker)"
	form_run Next f_jail || {
		term_close "unchanged"
		return
	}
	term_leave_form
	do_jail "$jail" on ${tries:+"maxretry=$tries"} ${within:+"findtime=$within"} ${ban:+"bantime=$ban"} ${log:+"logpath=$log" backend=auto}
}

f_ban() { ban_ok "$addr" || { form_bad addr "$SW" && return 1; }; }
f_allow() { addr_ok "$addr" || { form_bad addr "$SW" && return 1; }; }
do_new() { # i
	local what="" addr="" jail=""
	((SHEET == 1)) || {
		not_here i "it bans an address, allows one or adds a jail (BANS)"
		return
	}
	need_linux bans || return
	term_open "Bans"
	form_new
	form_add what "do" pick "" "" "ban an address|never ban an address|new jail"
	form_run Next || {
		term_close "unchanged"
		return
	}
	if [[ $what == "new jail" ]]; then
		term_leave_form
		do_newjail
		return
	fi
	jails
	form_new
	form_add addr "address" text "" "203.0.113.7, a range 203.0.113.0/24, or IPv6"
	[[ $what == ban* && -n $JL ]] && form_add jail "in the jail" pick "$([[ "|$JL|" == *"|sshd|"* ]] && echo sshd)" "its limits say how long" "$JL"
	form_run Next "$([[ $what == ban* ]] && echo f_ban || echo f_allow)" || {
		term_close "unchanged"
		return
	}
	term_leave_form
	if [[ $what == ban* ]]; then do_ban "$addr" "$jail"; else do_allow "$addr"; fi
}
term_leave_form() { # a form is done, the action that follows opens its own screen
	TERM_NOWAIT=1
	term_close
}

# --- One finding, one fix ---------------------------------------------------------
# From inside the folder, and only when it still is the one that was scanned:
# somebody may have put a link in its place since then.
# shellcheck disable=SC2016
CHMOD_SH='d=${1%/*}; n=${1##*/}; cd -P -- "${d:-/}" && [ "$(pwd -P)" = "${d:-/}" ] || { echo "a folder on the way is a link: nothing was changed" >&2; exit 1; }
[ -e "./$n" ] && [ ! -L "./$n" ] || { echo "it is not there any more" >&2; exit 1; }
if [ "$2" = ug-s ] && [ "$(ls -ldn "./$n" | awk "{ print \$2 }")" != 1 ]; then echo "the same file has another name too: look at it by hand" >&2; exit 1; fi
exec chmod "$2" "./$n"'
do_chmod() { # file what : o-w, go-w, o-rwx, u-s
	local f=$1 how=$2
	need_linux "file modes" || return
	case $how in o-w | go-w | o-rwx | ug-s) ;; *) return ;; esac
	# The list is as old as the scan, and a link would take us elsewhere.
	if ! as_root test -e "$f" || as_root test -L "$f"; then
		toast "$f is not there now (or its name has odd characters): R scans again" "$YE"
		return
	fi
	term_open "Rights of $f"
	as_root ls -ld -- "$f"
	printf '\n'
	[[ $how == ug-s ]] && printf '  %sNo package owns it, so nobody can say what it is for. Without the bit it runs with\n  the rights of whoever starts it; something may stop working.%s\n\n' "$YE" "$R"
	if ! confirm_yes "  Run chmod $how on it? [y/N] "; then
		term_close "unchanged"
	elif run_shown as_root sh -c "$CHMOD_SH" sh "$f" "$how"; then
		files_drop "$f" "$how"
		term_close "done: chmod $how $f" "$GR"
	else term_close "the rights are as before" "$RE"; fi
}
files_drop() { # file how : the saved scan no longer says what was just fixed
	local f=$STATE_DIR/files k m u p t=""
	[[ -r $f && $GATE == "" ]] || return 0
	while IFS='|' read -r k m u p; do
		[[ $p == "$1" && (($k == W && $2 == *o-w) || ($k == S && $2 == ug-s)) ]] || t+="$k|$m|$u|$p"$'\n'
	done <"$f"
	printf '%s' "$t" >"$f"
}
do_fix() { # x
	local a w
	sel_gi || return
	a=${Y_ARG[$GI]}
	case ${Y_KIND[$GI]} in
	sshd | mysshd)
		ssh_judge "$a" "${Y_X[$GI]}"
		if [[ $JC == [yr] ]]; then do_sshd "$a" "$JG"; else toast "$a is fine already; e sets another value" "$MU"; fi
		;;
	mode | ww) do_chmod "$a" "${Y_X[$GI]}" ;;
	suid) if [[ ${Y_VAL[$GI]} == known ]]; then toast "it belongs to a package or is accepted: nothing to fix" "$MU"; else do_chmod "$a" ug-s; fi ;;
	sysctl) # the system tool writes it, with its own question and undo
		need_linux "kernel values" || return
		term_open "Kernel value — $a"
		for w in $a; do run_tty bash "$ROOT_DIR/cli.sh" system sysctl "$w" "${Y_X[$GI]}"; done
		term_close
		;;
	owner) if [[ $a == - ]]; then not_here x "see the sheet it names"; else toast "that is fixed in the $a tool: O opens it" "$YE"; fi ;;
	match) not_here x "a Match block is edited by hand" ;;
	*) not_here x "this row says how to fix it" ;;
	esac
}

# --- SELinux and AppArmor -----------------------------------------------------------
do_selinux() {
	local now=${Y_VAL[$GI]} conf=${Y_X[$GI]} to l
	need_linux SELinux || return
	case $now in
	Enforcing) to=permissive ;;
	Permissive) to=enforcing ;;
	*)
		toast "it is off: set SELINUX=permissive in /etc/selinux/config, touch /.autorelabel, restart" "$YE"
		return
		;;
	esac
	term_open "SELinux: $to"
	if [[ $to == permissive ]]; then
		printf '  %sNothing is stopped any more, only written down. Good for finding a fault, not for staying.%s\n\n' "$YE" "$R"
	else printf '  What it now only writes down is stopped from here on: look at the denials on this sheet first.\n\n'; fi
	if ! confirm_yes "  Switch to $to now? [y/N] "; then
		term_close "unchanged"
		return
	fi
	if [[ $to == enforcing && $GATE == "" ]]; then # a wrong label on sshd or a home folder shuts everybody out
		wf_stamp
		if un_pending || ! un_arm "setenforce 0" "$STAMP"; then
			term_close "nothing changed: no undo timer could be started, or another change still waits for its answer" "$RE"
			return
		fi
	fi
	if ! run_shown as_root setenforce "$([[ $to == enforcing ]] && echo 1 || echo 0)"; then
		((UN_ON)) && un_disarm
		term_close "SELinux is as before" "$RE"
		return
	fi
	if ((UN_ON)); then
		printf '\n  %sThis session proves nothing, it stays open either way: log in from a second terminal now.%s\n' "$YE" "$R"
		un_keep "SELinux is enforcing" || return
		[[ $conf != "$to" ]] || return
		term_open "SELinux: after a restart"
	fi
	if [[ $conf != "$to" && -f /etc/selinux/config ]] && confirm_yes "  Also after a restart (/etc/selinux/config)? [y/N] "; then
		if ! wf_get /etc/selinux/config || ! wf_new < <(while IFS= read -r l || [[ -n $l ]]; do if [[ $l == SELINUX=* ]]; then printf 'SELINUX=%s\n' "$to"; else printf '%s\n' "$l"; fi; done < <(printf '%s' "$WF_OLD")) || ! wf_put "$TMPF" /etc/selinux/config; then
			drop_tmp
			term_close "$to now, but not after a restart: the file was not written" "$RE"
			return
		fi
		drop_tmp
	fi
	term_close "SELinux is $to" "$GR"
}
do_profile() { # AppArmor profile name
	local p=$1 to=enforce
	need_linux AppArmor || return
	[[ ${Y_VAL[$GI]} == enforce ]] && to=complain
	if ! PATH=$PATH:/usr/sbin command -v aa-enforce >/dev/null 2>&1; then
		toast "aa-enforce is missing: install apparmor-utils" "$YE"
		return
	fi
	if [[ $p == *//* || $p == -* ]]; then
		toast "$p is part of another profile: switch that one" "$YE"
		return
	fi
	term_open "AppArmor: $p"
	[[ $to == complain ]] && printf '  %sIt is no longer confined, only watched.%s\n\n' "$YE" "$R"
	if ! confirm_yes "  Switch it to $to? [y/N] "; then
		term_close "unchanged"
	elif run_shown as_root "aa-$to" "$p"; then
		term_close "$p: $to" "$GR"
	else term_close "$p is as before" "$RE"; fi
}

# --- File scans -------------------------------------------------------------------
# Every local file system, one find each. ls -b writes a line end in a name as \n,
# busybox ls as ?: a name cannot fake a line.
# shellcheck disable=SC2016
FILES_SH='nl=; ls -ldnb / >/dev/null 2>&1 && nl=b
own() { # path : 0 no package, 1 a package, nothing = cannot tell
	case $1 in *[*?[\\]*) echo 0; return ;; esac
	case $1 in /usr/*) o=${1#/usr} ;; *) o=/usr$1 ;; esac
	if command -v dpkg-query >/dev/null; then dpkg-query -S "$1" || dpkg-query -S "$o"
	elif command -v rpm >/dev/null; then rpm -qf "$1"
	elif command -v pacman >/dev/null; then pacman -Qo "$1"
	elif command -v apk >/dev/null; then apk info -W "$1" | grep "is owned by"
	else return; fi >/dev/null 2>&1 && echo 1 || echo 0
}
awk "\$3 ~ /^(ext[234]|xfs|btrfs|zfs|f2fs|jfs|reiserfs|bcachefs|tmpfs|ramfs)\$/ || \$2 == \"/\" { print \$2 }" /proc/mounts | sed "s/\\\\040/ /g" | sort -u | while IFS= read -r m; do
	case $m in /proc/* | /sys/* | /snap/* | /var/lib/docker/* | /var/lib/containerd/* | /var/lib/containers/* | /run/containerd/* | /run/docker/*) continue ;; esac
	[ -d "$m" ] || continue
	find "$m" -xdev \( -path /proc -o -path /sys -o -path /snap -o -path /var/lib/docker -o -path /var/lib/containerd -o -path /var/lib/containers \) -prune -o \( -type f \( -perm -4000 -o -perm -2000 -o -perm -0002 \) -o -type d -perm -0002 ! -perm -1000 \) -exec ls -ldn$nl {} + 2>/dev/null
done | sed "s/|/!/g; s/\\\\ / /g" | sort -u | {
	w=0
	while IFS= read -r l; do
		p=/${l#* /} m=${l%% *}
		case $m in d*) k=d ;; *) k=f; case $m in ???[sS]* | ??????[sS]*) echo "S|$m|$(own "$p")|$p" ;; esac ;; esac
		case $m in ????????w*) w=$((w + 1)); [ $w -le 300 ] && echo "W|$k||$p" ;; esac
	done
	[ $w -gt 300 ] && echo "X|$((w - 300)) more"
	:
}'

files_job() { # files | aide | rkhunter | chkrootkit : -> what files_store keeps
	local n=$1 rc t c
	local -a P=()
	[[ ${EUID:-1} == 0 ]] || P=(sudo -n)
	PATH=$PATH:/usr/sbin:/sbin
	if [[ $n == files ]]; then
		${P[@]+"${P[@]}"} true || return 1
		printf 'T|%s\n' "$(date +%s)"
		${P[@]+"${P[@]}"} sh -c "$FILES_SH" </dev/null | sort -t'|' -k1,1 -k4
		return
	fi
	case $n in
	aide)
		c=/etc/aide.conf
		[[ -e /etc/aide/aide.conf ]] && c=/etc/aide/aide.conf
		t=$(${P[@]+"${P[@]}"} aide --config="$c" --check 2>&1 </dev/null)
		rc=$?
		# 1 added, 2 removed, 4 changed, as a sum; from 14 on it is an error
		if ((rc > 7)); then rc=2; elif ((rc)); then rc=1; fi
		t=$(printf '%s\n' "$t" | awk -v rc="$rc" 'rc == 1 && /(Added|Removed|Changed) entries:[ \t]*[0-9]+/ { gsub(/[ \t]+/, " "); o = o (o ? "," : "") $0 } rc == 2 && NF { o = $0 } END { print rc ? o : "nothing changed since its database was made" }')
		;;
	rkhunter)
		t=$(${P[@]+"${P[@]}"} rkhunter --check --sk --rwo --nocolors 2>&1 </dev/null)
		rc=$?
		((rc > 1)) && rc=2
		t=$(printf '%s\n' "$t" | awk -v rc="$rc" '/^Warning/ { n++; if (!f) f = $0 } END { print rc ? (n + 0) " warnings: " f : "no warning" }')
		;;
	chkrootkit)
		t=$(${P[@]+"${P[@]}"} chkrootkit -q 2>&1 </dev/null)
		rc=$?
		if [[ $t == *INFECTED* ]]; then rc=1; elif ((rc > 1)); then rc=2; else rc=0; fi
		t=$(printf '%s\n' "$t" | awk -v rc="$rc" '/INFECTED/ { o = o (o ? "; " : "") $0 } END { print rc ? o : "nothing it knows was found" }')
		;;
	esac
	t=${t//[[:cntrl:]]/ }
	printf 'Z|%s|%s|%s|%s\n' "$n" "$(date +%s)" "$rc" "${t//|/!}"
}

files_store() { # result file : into state/ ; 1 = it is empty or could not be kept
	local l a b c d o=""
	[[ -s $1 ]] || return 1
	mkdir -p "$STATE_DIR" 2>/dev/null || return 1
	IFS= read -r l <"$1"
	if [[ $l == "Z|"* ]]; then
		l=${l#Z|}
		[[ -r $STATE_DIR/scans ]] && while IFS='|' read -r a b c d; do [[ $a == "${l%%|*}" ]] || o+="$a|$b|$c|$d"$'\n'; done <"$STATE_DIR/scans"
		printf '%s%s\n' "$o" "$l" >"$STATE_DIR/scans"
		return
	fi
	[[ $l == "T|"* ]] || return 1
	cat -- "$1" >"$STATE_DIR/files" || return 1
	# The first scan knows what packages brought; the rest is for a person to accept.
	[[ -e $STATE_DIR/suid.base ]] || while IFS='|' read -r a b c d; do [[ $a == S && $c == 1 ]] && printf '%s\n' "$d"; done <"$1" >"$STATE_DIR/suid.base"
	return 0
}

SCAN_KIND=""
do_scan() { # R
	local k="" list="a file scan" x
	need_linux "file scans" || return
	for x in aide rkhunter chkrootkit; do PATH=$PATH:/usr/sbin:/sbin command -v $x >/dev/null 2>&1 && list+="|$x"; done
	term_open "Scan the files"
	form_new
	form_add k "run" pick "" "it takes minutes and goes on while you look around" "$list"
	form_note "The file scan looks for SUID programs and for what everybody can write. The others are only offered when they are installed. A rescan (r) or leaving stops it."
	form_run Start || {
		term_close "unchanged"
		return
	}
	gate "run $k over all files" || {
		term_close "nothing was run"
		return
	}
	needs_sudo && ! as_root true && {
		term_close "it needs root" "$RE"
		return
	}
	term_leave_form
	[[ $k == a* && $k != aide ]] && k=files
	SCAN_KIND=$k SCAN_MSG=""
	[[ $k == files ]] && SCAN_KIND="the file scan"
	JOB=files
	BUSY_MSG="$SCAN_KIND runs…"
	bg_start files_job "$k" || {
		JOB=""
		toast "could not start it (no temporary folder)" "$RE"
	}
}
cli_scan() { # the verb: wait for it
	local t
	need_linux "file scans" || return
	gate "scan the files of this machine" || return
	t=$(mktemp "${TMPDIR:-/tmp}/security.XXXXXX") || return
	if files_job files >"$t" && files_store "$t"; then toast "scanned: security --list shows it" "$GR" && cli_done 0; else toast "the scan did not finish (root?)" "$RE" && cli_done 1; fi
	rm -f -- "$t"
}

do_accept() { # A : the SUID files of the last scan are known from now on
	local f=$STATE_DIR/files k m u p n=0 l="" base=$'\n'
	need_linux "the list" || return
	if [[ ! -r $f ]]; then
		toast "scan first (R)" "$YE"
		cli_done 1
		return
	fi
	[[ -r $STATE_DIR/suid.base ]] && base+=$(cat "$STATE_DIR/suid.base")$'\n'
	while IFS='|' read -r k m u p; do
		[[ $k == S ]] || continue
		l+=$p$'\n'
		[[ $base == *$'\n'"$p"$'\n'* ]] && continue
		n=$((n + 1))
		[[ $n == 1 ]] && term_open "Accept the SUID programs"
		printf '  %s  %s%s\n' "$m" "$p" "$([[ $u == 0 ]] && printf '  %sno package owns it%s' "$RE" "$R")"
	done <"$f"
	if ((! n)); then
		cli_same "every one of them is known already"
		return
	fi
	printf '\n  Accept only what you know: from now on --check is silent about them.\n\n'
	if ! confirm_yes "  Accept these $n? [y/N] "; then
		term_close "unchanged"
	elif gate "accept $n SUID programs" && printf '%s' "$l" >"$STATE_DIR/suid.base"; then
		cli_done 0
		term_close "accepted" "$GR"
	else
		cli_done 1
		term_close "nothing changed" "$RE"
	fi
}

# --- Look, test, restore ----------------------------------------------------------
show_test() { # sheet
	PATH=$PATH:/usr/sbin:/sbin
	if [[ $1 != 1 ]] && command -v sshd >/dev/null 2>&1; then
		printf '=== sshd -t\n'
		as_root sshd -t 2>&1 && printf 'The settings of sshd are valid.\n'
		if way_in; then printf '%s can log in again: %s\n\n' "$ME" "${WHY:-yes}"; else printf '%s\n\n' "$WHY"; fi
	fi
	if [[ $1 != 2 ]] && command -v fail2ban-client >/dev/null 2>&1; then
		printf '=== fail2ban-client -t\n'
		as_root fail2ban-client -t 2>&1
	fi
	return 0
}
do_test() { # T
	need_linux "the test" || return
	term_open "Test of the settings"
	page show_test "$SHEET"
	term_close
}
do_log() { # L
	need_linux "the log" || return
	case $SHEET in
	1)
		term_open "The ban log"
		if as_root test -s /var/log/fail2ban.log; then page_file /var/log/fail2ban.log end; elif command -v journalctl >/dev/null 2>&1; then page_journal as_root journalctl -u fail2ban -u crowdsec --no-pager; else printf '  There is no log of fail2ban here.\n'; fi
		;;
	5)
		term_open "The audit log, today"
		if PATH=$PATH:/usr/sbin:/sbin command -v ausearch >/dev/null 2>&1; then page as_root ausearch -i -ts today; elif as_root test -s /var/log/audit/audit.log; then page_file /var/log/audit/audit.log end; else printf '  There is no audit log here.\n'; fi
		;;
	*)
		not_here L "the ban log (BANS) and the audit log (AUDIT)"
		return
		;;
	esac
	term_close
}

raw_one() { # cmd… : its output under its name, when it exists
	local n=$1
	[[ $n == as_root ]] && n=$2
	command -v "$n" >/dev/null 2>&1 || return 0
	printf '=== %s\n' "${*#as_root}"
	"$@" 2>&1 </dev/null
	printf '\n'
}
show_raw() { # sheet
	local j
	PATH=$PATH:/usr/sbin:/sbin
	case $OSK:$1 in
	windows:*) sec_ps ;;
	macos:*) raw_one spctl --status && raw_one csrutil status && raw_one fdesetup status ;;
	*:1)
		raw_one as_root fail2ban-client status
		for j in ${JL//|/ }; do raw_one as_root fail2ban-client status "$j"; done
		raw_one as_root cscli decisions list
		;;
	*:3) raw_one sestatus && raw_one as_root aa-status && raw_one as_root ausearch -m avc -ts today -i ;;
	*:4) cat "$STATE_DIR/files" "$STATE_DIR/scans" 2>/dev/null || printf 'No scan yet.\n' ;;
	*:5) raw_one as_root auditctl -s && raw_one as_root auditctl -l && raw_one as_root aureport --summary ;;
	*) raw_one as_root sshd -T ;;
	esac
}
do_raw() { # v
	action_busy && return
	if [[ -n $FX ]]; then
		toast "saved output is shown: no raw output" "$YE"
		return
	fi
	jails
	term_open "${SHEET_FULL[$SHEET]}, raw"
	page show_raw "$SHEET"
	term_close
}

do_restore() { # U : one of our backups
	local pick=""
	need_linux backups || return
	wf_backups "${SSHD_FILE##*/}.*" "${JAIL_FILE##*/}.*" "config.[0-9]*"
	if [[ -z $WF_LIST ]]; then
		toast "no backups yet: one is made before a file of ours is changed again" "$TX"
		return
	fi
	term_open "Restore a backup"
	form_new
	form_add pick "backup" pick "" "file, date and time" "$WF_LIST"
	form_run Show || {
		term_close "unchanged"
		return
	}
	wf_open "$WF_DIR/$pick" || {
		term_close "nothing changed: the backup cannot be read" "$RE"
		return
	}
	case $pick in
	"${SSHD_FILE##*/}."*) if can_sshd; then put_sshd "Put it back?" "sshd settings restored"; else
		drop_tmp
		term_close "nothing changed" "$YE"
	fi ;;
	config.*) # /etc/selinux/config, for the next start
		wf_diff /etc/selinux/config "$TMPF"
		if confirm_yes "  Put it back? It counts from the next start. [y/N] " && wf_put "$TMPF" /etc/selinux/config; then term_close "the SELinux setting is restored" "$GR"; else term_close "nothing changed"; fi
		drop_tmp
		;;
	*) if can_jail; then put_jail "Put it back?" "fail2ban settings restored"; else
		drop_tmp
		term_close "nothing changed" "$YE"
	fi ;;
	esac
}

do_edit() { # e
	sel_gi || return
	case ${Y_KIND[$GI]} in
	sshd | mysshd) do_sshd "${Y_ARG[$GI]}" ;;
	jail) do_newjail "${Y_ARG[$GI]}" ;;
	*) not_here e "it edits an sshd value (SSHD) or the limits of a jail (BANS)" ;;
	esac
}
do_remove() { # d
	sel_gi || return
	case ${Y_KIND[$GI]} in
	ban | csban) do_unban "${Y_ARG[$GI]}" ;;
	allow) do_unallow "${Y_ARG[$GI]}" ;;
	jail) do_unjail "${Y_ARG[$GI]}" ;;
	mysshd | sshd) do_unsshd "${Y_ARG[$GI]}" ;;
	*) not_here d "it unbans, and takes back what this tool wrote" ;;
	esac
}
do_toggle() { # t
	sel_gi || return
	case ${Y_KIND[$GI]} in
	jail) do_jail "${Y_ARG[$GI]}" "$([[ ${Y_VAL[$GI]} == on ]] && echo off || echo on)" ;;
	selinux) do_selinux ;;
	aap) do_profile "${Y_ARG[$GI]}" ;;
	*) not_here t "it switches a jail (BANS), SELinux or a profile (MAC)" ;;
	esac
}
activate() { # Enter / o / second click
	action_busy && return
	sel_gi || return
	case ${Y_KIND[$GI]} in
	owner) if [[ ${Y_ARG[$GI]} == - ]]; then do_raw; else sheet_open_tool "${Y_ARG[$GI]}"; fi ;;
	sshd | mysshd) do_edit ;;
	sysctl | mode | ww) do_fix ;;
	ban | csban) do_remove ;;
	jail) do_toggle ;;
	*) do_raw ;;
	esac
}

handle_ev() {
	EV="${1:-$EV}"
	local rc=0
	sheet_ev || rc=$?
	((rc == 1)) && return 1
	((rc == 2)) && case "$EV" in
	KEY:x) do_fix ;;
	KEY:i) do_new ;;
	KEY:e) do_edit ;;
	KEY:d) do_remove ;;
	KEY:t) do_toggle ;;
	KEY:R) do_scan ;;
	KEY:A) do_accept ;;
	KEY:T) do_test ;;
	KEY:L) do_log ;;
	KEY:U) do_restore ;;
	KEY:v) do_raw ;;
	KEY:O) sheet_jump "opens the tool that owns the finding" ;;
	KEY:r) action_busy || start_scan "rescanned" ;;
	esac
	return 0
}

# --- Without a terminal -----------------------------------------------------------
need_libs() { # flag
	[[ -n ${_UT_LIB_LOADED:-} && -n ${_CHECK_LIB_LOADED:-} && -n ${_NT_LIB_LOADED:-} && -n ${_SK_LIB_LOADED:-} && -n ${_FILES_LIB_LOADED:-} && -n ${_ROWS_LIB_LOADED:-} && -n ${_TUI_LIB_LOADED:-} && -n ${_UN_LIB_LOADED:-} ]] && return 0
	printf 'security: %s needs lib/ from the toolbox\n' "$1" >&2
	return 1
}

scan_now() {
	scan_apply <<EOT
$(scan_job)
EOT
}

cli_verb() { # one of tool.conf's verbs= (act_cli, lib/tui.sh)
	local v=$1 a=${2:-} f n=0
	if [[ $v == keep ]]; then # the undo timer of an earlier call
		for f in "$STATE_DIR"/rollback-*.token; do [[ -e $f ]] && n=1; done
		if ((! n)); then
			cli_bad "no undo timer is running: nothing to keep, or it already undid the change"
		elif UN_TOKEN="" && un_disarm; then
			toast "✔ kept: the undo timer is stopped" "$GR"
			cli_done 0
		elif [[ -z $GATE ]]; then
			toast "✖ too late: the timer has already undone it" "$RE"
			cli_done 1
		fi
		return
	fi
	scan_now
	build_list
	case $v in
	ban) if addr_ok "$a"; then do_ban "$a" "${3:-}"; else cli_bad "$SW"; fi ;;
	unban) do_unban "$a" ;;
	allow) do_allow "$a" ;;
	allow-remove) do_unallow "$a" ;;
	jail-on) if log_ok "${3:-}"; then do_jail "$a" on ${3:+"logpath=$3" backend=auto}; else cli_bad "\"$3\" is no log: $LOG_SW"; fi ;;
	jail-off) do_jail "$a" off ;;
	sshd-set) do_sshd "$a" "${3:-}" ;;
	sshd-remove) do_unsshd "$a" ;;
	scan-files) cli_scan ;;
	accept-files) do_accept ;;
	esac
}

tool_check() { # --check [NAME]… : lib/check.sh holds the contract
	local n
	need_libs --check || return 3
	ck_begin security "$@" || return "$CK_RC"
	scan_now
	((${#Y_KEY[@]})) || ck_add unknown - "nothing here tells about security"
	rw_check
	for n in score sshd jails suid aide mac; do # known names, nothing to say
		[[ " ${RC_NM[*]:-} " == *" $n "* ]] || ck_add na $n "nothing of this kind here"
	done
	ck_end
}

print_json() { # --list --json
	need_libs --json || return 1
	scan_now
	js_open security
	js_val percent# "$F_score" incomplete? "${F_unsure:-0}"
	js_val problem "${F_bad#* }"
	rw_json
	js_close
}

print_plain() {
	need_libs --list || return 1
	printf '\n  %s %s\n' "SECURITY" "$TOOLBOX_VERSION"
	scan_now
	[[ -n $F_score ]] && printf '\n  Score: %s%% of the hardening checks%s\n' "$F_score" "$([[ -n $F_unsure ]] && printf ' (a third or more could not be looked at)')"
	rw_plain
	printf '\n  %s\n\n' "Run ./cli.sh security in a terminal for the interactive UI."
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
	if [[ -z ${_TUI_LIB_LOADED:-} || -z ${_UT_LIB_LOADED:-} || -z ${_FILES_LIB_LOADED:-} || -z ${_ROWS_LIB_LOADED:-} || -z ${_NT_LIB_LOADED:-} || -z ${_SK_LIB_LOADED:-} ]]; then
		printf 'security: missing shared libraries in %s\n' "$SCRIPT_DIR/../../lib" >&2
		printf 'security: the TUI needs the toolbox root (lib/ two levels up).\n' >&2
		exit 1
	fi
	TUI_TITLE="SECURITY"
	TUI_DWG="SEC-028"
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
			act_cli security "$@"
			exit $?
		fi
		printf 'security: unknown argument "%s" (see --help)\n' "$1" >&2
		exit 2
		;;
	esac
	if [[ ! -t 0 || ! -t 1 ]]; then
		print_plain
		exit $?
	fi
	main
fi
