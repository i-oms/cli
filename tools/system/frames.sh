# frames.sh — the system tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: scan lines as
# scan_job prints them go through the real scan_apply; nothing is asked.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="SYSTEM"
	TUI_DWG="SYS-026"
	SUDO=sudo
	return 0
}

fr_rows() {
	scan_apply <<EOF
F|host|web1
F|ntp|no
F|ntpd|no
F|reboot|1
Y|0|host|Hostname|web1|web1|d||e changes it
Y|0|raw|Operating system||Debian GNU/Linux 12 (bookworm) with a long name|d||
Y|0|none|Machine id||0123456789abcdef0123456789abcdef|d||must be different on every machine: a cloned disk copies it
Y|0|group|LAST STARTS|||h||
Y|0|none|Start -1||Mon 2026-12-21 08:00:00 UTC|d||
Y|1|none|Local time||2026-12-28 10:00:00 CET|d||
Y|1|zone|Time zone|Europe/Berlin|Europe/Berlin|d||e changes it; running programs keep the old one until they restart
Y|1|ntp|In sync||no|r||the clock is on its own: certificates, logins and logs go wrong when it drifts
Y|1|none|Offset||0.812345 seconds slow of NTP time|y||how far this clock is from the server
Y|2|group|SET BY THE TOOLBOX|||h||
Y|2|mysysctl|net.core.somaxconn|4096|4096|g|4096|in /etc/sysctl.d/90-toolbox.conf; d takes it out
Y|2|mysysctl|vm.swappiness|60|60|y|10|/etc/sysctl.d/90-toolbox.conf says 10: a later file or a program set something else
Y|2|group|KERNEL VALUES|||h||
Y|2|sysctl|net.ipv4.conf.all.accept_redirects|1|1|y|0|servers usually have 0 · a stranger should not change the routes of a server
Y|2|sysctl|net.ipv4.ip_local_port_range|32768 60999|32768 60999|d||ports for outgoing connections; a busy proxy needs many
Y|2|group|INSTALLED KERNELS|||h||
Y|2|oldkernel|6.1.0-9-amd64|6.1.0-9-amd64|old|d||neither running nor the newest: c removes the old ones
Y|2|kernel|6.1.0-20-amd64||running|g||
Y|2|group|MODULES|||h||
Y|2|modules|Loaded modules||143|d||Enter lists them
Y|3|group|THIS SHELL|||h||
Y|3|ulimit|open files|n|1024|d|1048576|soft limit; hard limit 1048576. i sets one for a user at the next login
Y|3|group|LOGIN LIMITS (LIMITS.D)|||h||
Y|3|mylimit|@developers nofile|@developers - nofile 65535|65535|g|-|in /etc/security/limits.d/90-toolbox.conf; d takes it out
Y|4|none|Memory||7.5G|d||2.4G of it is available
Y|4|none|Swap in use|72|72%|y||1.4G of 2.0G
Y|4|group|DEVICES|||h||
Y|4|swapdev|/dev/disk/by-uuid/0123-very-long-device-name|/dev/x|on|g|100|partition · 2.0G · 1.4G in use · priority -2
Y|4|swapdev|/swapfile|/swapfile|off|y|0|in /etc/fstab, but not in use: t switches it on
Y|5|raw|Processor||13th Gen Intel(R) Core(TM) i5-13420H|d||12 logical processors
Y|5|group|DISKS|||h||
Y|5|none|日本語ディスク||476.9G|g||SSD · Healthy
Y|5|group|SENSORS|||h||
Y|5|raw|coretemp Package id 0||101 °C|r||high from 80 °C, critical from 100 °C
Y|6|none|Restart needed||yes|y||a restart is needed for: linux-image-6.1.0-41-amd64 (for 9d 2h)
Y|6|sched|Scheduled reboot|reboot|2026-12-28 23:30|y||Enter cancels it
EOF
}

frames_states() {
	printf '%s\n' identity time kernel limits swap hardware power search noresults help settings empty loading busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' kernelend toast swapoff sensor
}

frames_deep() { printf '%s\n' kernel time help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	fr_rows
	case $st in
	time) SHEET=1 SEL=2 ;;
	kernel | kernelend) SHEET=2 SEL=2 ;;
	compact) SHEET=2 SEL=2 DENSITY=compact ;;
	limits) SHEET=3 SEL=3 ;;
	swap | swapoff) SHEET=4 SEL=3 ;;
	hardware | sensor) SHEET=5 ;;
	power) SHEET=6 SEL=1 ;;
	search) SHEET=2 SEARCHING=1 QUERY="net" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	empty) scan_apply </dev/null ;;
	loading)
		scan_apply </dev/null
		LOADED=0 BG_PID=$$ JOB=scan BUSY_MSG="reading this machine…"
		;;
	busy) BG_PID=$$ JOB=scan BUSY_MSG="reading this machine…" ;;
	toast) TOAST="/swapfile holds 1.4G, only 600.0M of memory is available: programs would be killed" TOASTC=$RE ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	case $st in kernelend | swapoff | sensor) SEL=$((COUNT - 1)) ;; esac
	return 0
}
