# frames.sh — the users tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: a Linux
# shadow host fed through scan_apply exactly as scan_job output would be
# (O/U/G/K/R/H/A/X/S/N lines — derive() then computes states, groups, sudo
# and ssh access for real), plus a small Windows set for its branches.
# Nothing here runs getent, ssh-keygen or writes a file.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="USERS MANAGER"
	TUI_DWG="USR-018"
	SUDO=""
	return 0
}

fr_users_reset() {
	U_NAME=() U_UID=() U_GID=() U_GECOS=() U_HOME=() U_SHELL=() U_HOMEOK=()
	U_PW=() U_LASTCHG=() U_MIN=() U_MAX=() U_EXP=() U_WIN=()
	G_NAME=() G_GID=() G_MEM=()
	K_USER=() K_FILE=() K_LINE=() K_OFF=() K_OPTS=() K_TYPE=() K_BITS=() K_FP=()
	K_CMT=() K_B64=() K_RAW=()
	R_FILE=() R_LINE=() R_KIND=() R_WHO=() R_NOPW=() R_TEXT=()
	H_KEY=() H_VAL=()
	L_KIND=() L_USER=() L_FROM=() L_WHEN=() L_N=() L_EXTRA=()
	UOS="" TOOLSET="" ME="" OP=""
	HAS_SUDO=0 HAS_VISUDO=0 SHADOW_OK=0 SUDOERS_OK=0
	UID_MIN=1000 TODAY=20790 ADMIN_GRP=""
	IS_ROOT=0 ADMIN=0
	SESS_FP="" SESS_USER="" AUTHSRC="" NOTES=()
	ST=pending ST_ERR=""
	SHOW_SYS=0
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	return 0
}

# A Linux host at TODAY=20790 (2026-12-13): root, the operator dev (sudo by
# group and by rule, two keys), deploy (keys only, sudo via an alias), a
# locked service account whose keys still log in, an empty-password temp
# account, must-change and expired passwords, a nologin system bot, a
# long-named user and one whose home is gone. sshd allows dev+deploy only.
fr_users_linux() {
	fr_users_reset
	scan_apply <<'EOF'
O|linux|shadow|dev|dev|1|1|1|1|1||1000|20790|sudo
U|root|0|0|root|/root|/bin/bash|1|!|20600|0|99999||
U|dev|1000|1000|Dev Ops|/home/dev|/bin/bash|1|$6$rounds=5000$saltsalt$hashhash|20700|0|99999||
U|deploy|1001|1001|Deploy Bot|/home/deploy|/bin/bash|1|*|20600|0|99999||
U|oldsvc|1002|1002||/home/oldsvc|/usr/sbin/nologin|1|!$6$hashhash|20500|0|99999||
U|temp|1003|1003||/home/temp|/bin/bash|1||20500|0|99999||
U|mustchg|1004|1004||/home/mustchg|/bin/bash|1|$6$hashhash|0|0|30||
U|expired|1005|1005||/home/expired|/bin/bash|1|$6$hashhash|20000|0|99999|20700|
U|pwxp|1006|1006||/home/pwxp|/bin/bash|1|$6$hashhash|20600|0|30||
U|sysbot|999|999||/var/lib/sysbot|/usr/sbin/nologin|1|*|0|0|99999||
U|very-long-username-that-must-clip|1007|1007||/home/very-long-username-that-must-clip|/bin/bash|1|$6$hashhash|20780|0|99999||
U|misshome|1008|1008||/home/gone|/bin/bash|0|$6$hashhash|20780|0|99999||
G|root|0|
G|sudo|27|dev
G|dev|1000|
G|deploy|1001|
G|docker|999|dev
G|wheel|10|
G|mail|8|dev,deploy
K|dev|/home/dev/.ssh/authorized_keys|1|0||ED25519||SHA256:Ab3dEf6Gh9JkLmNoPqRsTuVwXyZ0123456789abcd|dev@laptop|AAAAC3NzaC1lZDI1NTE5AAAAI.example|ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI.example dev@laptop
K|dev|/home/dev/.ssh/authorized_keys|2|1|from="10.0.0.0/8"|RSA|2048|SHA256:OldRsaKeyFingerprintValue1234567|old laptop (off)|AAAAB3NzaC1yc2EAAAADAQABAAABg.example|from="10.0.0.0/8" ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABg.example old laptop
K|deploy|/home/deploy/.ssh/authorized_keys|1|0||ED25519||SHA256:DeployKeyFingerprintValue12345678|ci deploy|AAAAC3NzaC1lZDI1NTE5AAAAJ.example|ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAJ.example ci deploy
K|oldsvc|/home/oldsvc/.ssh/authorized_keys|1|0||ED25519||SHA256:SvcKeyFingerprintValue12345678901|svc key|AAAAC3NzaC1lZDI1NTE5AAAAK.example|ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAK.example svc key
R|/etc/sudoers.d/dev|1|rule|dev|0|dev ALL=(ALL) ALL
R|/etc/sudoers|2|rule|%sudo|0|%sudo ALL=(ALL:ALL) ALL
R|/etc/sudoers.d/backup|1|rule|backup|1|backup ALL=(ALL) NOPASSWD: /usr/bin/rsync
R|/etc/sudoers|5|alias|ADMINS|0|User_Alias ADMINS = dev, deploy
R|/etc/sudoers.d/deploy|1|rule|ADMINS|0|ADMINS ALL=(ALL) ALL
R|/etc/sudoers|9|defaults||0|Defaults env_reset, mail_badpass
H|PermitRootLogin|prohibit-password
H|PasswordAuthentication|yes
H|AllowUsers|dev deploy
A|dev|10.0.0.14|x|publickey|x|2026-12-13 11:58:00
A|deploy|10.0.0.15|x|publickey|x|2026-12-13 11:20:00
X|198.51.100.7|42|admin|2026-12-13 11:40:00
X|203.0.113.9|7|oracle|2026-12-13 10:15:00
S|SHA256:Ab3dEf6Gh9JkLmNoPqRsTuVwXyZ0123456789abcd|dev
N|src:/var/log/auth.log
EOF
	return 0
}

# Windows: one normal admin account, one disabled, Administrators members.
fr_users_win() {
	fr_users_reset
	scan_apply <<'EOF'
O|windows|net|dev|dev|1|1|0|0|0|1|windows|1000|0|Administrators|1
U|dev|-|-|Dev Ops|C:/Users/dev||1|win|||||active=Yes;pwset=12/1/2026;pwexp=Never;last=12/13/2026 11:58 AM;exp=Never
U|guest|-|-|Guest|C:/Users/Guest||1|win|||||active=No;pwset=Never;pwexp=Never;last=Never;exp=Never
G|Administrators|-|dev
G|Users|-|dev,guest
G|Guests|-|guest
R|local group|0|admin|dev|0|member of Administrators
EOF
	return 0
}

frames_states() {
	printf '%s\n' users groups keys logins sudo search noresults help settings \
		pending empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' usrroot usrdeploy usrlocked usrempty usrmust usrexp usrpwxp \
		usrmisshome usrlong showsys grpsudo grpempty keyweak keydeploy \
		logok sudonopw sudoalias winacc end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. users carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' users help
}

fr_users_pick() { # f_idx value : select the row holding it
	local k
	for ((k = 0; k < COUNT; k++)); do
		[[ ${F_IDX[$k]} == "$1" ]] && {
			SEL=$k
			return 0
		}
	done
	return 1
}

frames_apply() { # STATE
	local st=$1
	SHEET=0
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
	DENSITY=auto
	FRAME_CLEAR=0
	FR_COLS=""
	FR_ROWS=""
	BG_PID=0
	BUSY_MSG=""
	BUSY_PCT=-1
	MARKS=" "
	NMARK=0
	fr_users_linux

	case $st in
	users | usrroot | usrdeploy | usrlocked | usrempty | usrmust | usrexp | \
		usrpwxp | usrmisshome | usrlong) SHEET=0 ;;
	showsys)
		SHEET=0
		SHOW_SYS=1
		;;
	groups | grpsudo | grpempty) SHEET=1 ;;
	keys | keyweak | keydeploy) SHEET=2 ;;
	logins | logok) SHEET=3 ;;
	sudo | sudonopw | sudoalias) SHEET=4 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="dev"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-user"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_users_reset
		ST=pending
		LOADED=0
		;;
	empty)
		fr_users_reset
		scan_apply <<'EOF'
O|linux|shadow|dev|dev|1|1|1|1|1||1000|20790|sudo
EOF
		;;
	toast)
		TOAST="✔ added key to deploy"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="reading accounts…"
		;;
	compact) DENSITY=compact ;;
	smallfull)
		DENSITY=comfortable
		FR_COLS=50
		FR_ROWS=10
		;;
	tiny)
		FR_COLS=32
		FR_ROWS=6
		;;
	winacc)
		SHEET=0
		fr_users_win
		;;
	end) SHEET=4 ;;
	esac

	build_list

	case $st in
	usrroot) fr_users_pick 0 ;;
	usrdeploy) fr_users_pick 2 ;;
	usrlocked) fr_users_pick 3 ;;
	usrempty) fr_users_pick 4 ;;
	usrmust) fr_users_pick 5 ;;
	usrexp) fr_users_pick 6 ;;
	usrpwxp) fr_users_pick 7 ;;
	usrlong) fr_users_pick 9 ;;
	usrmisshome) fr_users_pick 10 ;;
	showsys) fr_users_pick 8 ;;
	grpsudo) fr_users_pick 1 ;;
	grpempty) fr_users_pick 5 ;;
	keyweak) fr_users_pick 1 ;;
	keydeploy) fr_users_pick 2 ;;
	logok) fr_users_pick 3 ;;
	sudonopw) fr_users_pick 2 ;;
	sudoalias) fr_users_pick 3 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
