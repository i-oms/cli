# frames.sh — the updates tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: scan lines as
# scan_job prints them go through the real scan_apply; no manager is asked.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="UPDATE MANAGER"
	TUI_DWG="UPD-022"
	SUDO=sudo
	return 0
}

fr_apt() {
	local n=$((NOW0 + SECONDS))
	scan_apply <<EOF
B|apt|$((n - 7200))|
B|brew|$((n - 40 * 86400))|
P|apt|openssh-server|1:9.2p1-2+deb12u6|1:9.2p1-2+deb12u7|Debian-Security:12/oldstable-security|1|
P|apt|linux-image-6.1.0-41-amd64-with-a-very-long-package-name-that-is-cut|6.1.158-1|6.1.159-1|Debian-Security:12/oldstable-security, Debian:12.14/oldstable|1|
P|apt|bash|5.2.15-2+b8|5.2.15-2+b10|Debian:12.14/oldstable|0|
P|apt|tzdata|2026a-0+deb12u1|2026c-0+deb12u1|Debian:12.14/oldstable|0|
P|apt|docker-ce|||||kept
P|brew|日本語-package|1.0|1.1|||
H|apt|tzdata||apt-mark hold
H|apt|postgresql-16||apt-mark hold
T|apt|2026-12-28 07:15:05|upgrade|3|apt-get -y -q upgrade --with-new-pkgs --a-long-command-line-that-does-not-fit|libc6 2.36-9+deb12u14 > 2.36-9+deb12u15, login 1:4.13+dfsg1-1 > 1:4.13.1, zlib1g 1.2.13 > 1.2.14|
T|apt|2026-12-20 01:00:00|install, remove|2|/usr/bin/unattended-upgrade|openssl 3.0.22, libssl1.1|
T|dnf|2026-12-01 10:00|Upgrade|12|dnf upgrade||7
Y|apt|2.6.1|g|package manager
Y|restart|needed|y|a restart is needed for: linux-image-6.1.0-41-amd64, linux-base
Y|automatic|off|d|unattended-upgrades is not switched on (dpkg-reconfigure unattended-upgrades)
Y|apt cache|1.2G|d|downloaded packages and lists; the disk tool (O) cleans them
O|apt|libfoo1
O|apt|libbar2
EOF
}

fr_none() { # nothing pending, lists fresh
	scan_apply <<EOF
B|apk|$((NOW0 + SECONDS - 600))|
Y|apk|2.14.4|g|package manager
EOF
}

frames_states() {
	printf '%s\n' pending security marked held history system search noresults help settings empty stale loading busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' error nomanager toast historydnf kept end
}

frames_deep() { printf '%s\n' pending history help; }

frames_apply() { # STATE
	local st=$1 i
	SHEET=0 SEL=0 OFF=0
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1 MARKS=" "
	fr_apt
	case $st in
	marked) MARKS=" apt:bash apt:openssh-server " ;;
	held) SHEET=1 ;;
	history | historydnf) SHEET=2 ;;
	system) SHEET=3 ;;
	search) SEARCHING=1 QUERY="secur" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	empty) fr_none ;;
	stale) scan_apply <<<"B|apt|0|" ;;
	error) scan_apply <<<"B|dnf|0|Error: Cache-only enabled but no cache for repository \"baseos\" with a long message" ;;
	nomanager) scan_apply </dev/null ;;
	loading)
		scan_apply </dev/null
		LOADED=0 BG_PID=$$ JOB=scan BUSY_MSG="asking the package managers…"
		;;
	busy) BG_PID=$$ JOB=scan BUSY_MSG="asking the package managers…" ;;
	toast) TOAST="tzdata is held: H releases it first" TOASTC=$YE ;;
	compact) DENSITY=compact ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	case $st in
	security) SEL=1 ;;
	historydnf | end) SEL=$((COUNT > 0 ? COUNT - 1 : 0)) ;;
	kept) for ((i = 0; i < COUNT; i++)); do [[ ${F_NAME[$i]} == docker-ce ]] && SEL=$i; done ;;
	esac
	return 0
}
