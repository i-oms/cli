# frames.sh — the services tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the systemd
# set is fed through scan_apply exactly as scan_job output would be
# (B/V/G/M/K/Z/A lines, which also computes V_ORD and FAIL_ORD), and nothing
# here runs systemctl, journalctl or writes a file.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="SERVICES MANAGER"
	TUI_DWG="SVC-006"
	SUDO=""
	# The marks (W) of the fixture host, never the user's own file.
	must_load() { MUST=$'\n'"system|cron.service"$'\n'"system|nginx.service"$'\n'"system|gone.service"$'\n'; }
	return 0
}

fr_svc_reset() {
	V_UNIT=() V_NAME=() V_KIND=() V_ACT=() V_SUB=() V_BOOT=() V_DESC=() V_PID=()
	V_MEM=() V_CPU=() V_SINCE=() V_RST=() V_PATH=() V_DROP=() V_POL=() V_VEND=()
	V_EXTRA=() V_RES=() V_ORD=() FAIL_ORD=()
	G_UNIT=() G_TEXT=()
	T_UNIT=() T_NAME=() T_ACT=() T_BOOT=() T_NEXT=() T_LAST=() T_TRIG=() T_CAL=() T_DESC=()
	A_TIME=() A_UNIT=() A_MS=()
	K_UNIT=() K_KIND=() K_ACT=() K_SUB=() K_BOOT=() K_WHAT=() K_RUNS=() K_CON=() K_ACC=() K_PATH=() K_DESC=()
	BK=pending BK_VER="" BK_NOTE=""
	SCOPE=system
	ADMIN=0
	BOOT_TOTAL=""
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	CNT=(0 0 0 0 0)
	return 0
}

# A systemd host: running vendor units, one own unit with a drop-in, a
# stopped cron, a failed web app, a looping service (9 restarts), a getty
# template, a masked unit, an activating and a paused one, a long-named
# own service and one without a description — plus timers and boot blame.
fr_svc_systemd() {
	fr_svc_reset
	scan_apply <<'EOF'
B|systemd|system|systemd 252|1|
V|nginx.service|nginx|svc|active|running|enabled|High performance web server|1234|48210|3600000000000|2026-12-07 09:14:22 UTC|0|/usr/lib/systemd/system/nginx.service|10-limits.conf|on-failure|1||
V|sshd.service|sshd|svc|active|running|enabled|OpenSSH server|900|8192|720000000000|2026-12-07 09:14:25 UTC|0|/usr/lib/systemd/system/ssh.service||on-failure|1||
V|docker.service|docker|svc|active|running|enabled|Docker Application Container Engine|2345|412000|86400000000000|2026-12-07 09:15:02 UTC|2|/usr/lib/systemd/system/docker.service||always|1||
V|myapp.service|myapp|svc|active|running|enabled|My app (written with this tool)|3456|65536|123456789000|2026-12-08 10:00:00 UTC|0|/etc/systemd/system/myapp.service|10-env.conf|on-failure|0||
V|cron.service|cron|svc|inactive|dead|disabled|Regular background program processing daemon|||||0|/usr/lib/systemd/system/cron.service||no|1||
V|failed-web.service|failed-web|svc|failed|failed|disabled|Broken web app|||||1|/etc/systemd/system/failed-web.service||on-failure|0||exit-code
V|looping-svc.service|looping-svc|svc|active|running|enabled|Flappy service|4567|12345|90000000000|2026-12-13 11:41:33 UTC|9|/etc/systemd/system/looping-svc.service||always|0||
V|getty@.service|getty@|tpl|inactive||static|Getty on tty||||||/usr/lib/systemd/system/getty@.service||no|1|getty@tty1 getty@tty2|
V|masked-svc.service|masked-svc|svc|inactive|dead|masked|Masked service|||||0|/etc/systemd/system/masked-svc.service||no|0||
V|very-long-service-name-that-must-clip-in-the-row.service|very-long-service-name-that-must-clip-in-the-row|svc|active|running|enabled|Own long-named service|5678|20480|60000000000|2026-12-13 08:00:00 UTC|0|/etc/systemd/system/very-long-service-name-that-must-clip-in-the-row.service||on-failure|0||
V|slow-start.service|slow-start|svc|activating|start|enabled|Slow starter|6789|4096|5000000000|2026-12-13 11:59:40 UTC|0|/etc/systemd/system/slow-start.service||on-failure|0||
V|db.service|db|svc|active|paused|enabled|Database (paused by hand)|7890|1048576|172800000000000|2026-12-07 09:16:00 UTC|0|/usr/lib/systemd/system/db.service|||1||
V|silent|silent|svc|active|running|||7891|8192|3600000000000|2026-12-07 09:14:30 UTC|0|/etc/systemd/system/silent.service||no|0||
V|logrotate.service|logrotate|svc|inactive|dead|static|Rotate log files|||||0|/usr/lib/systemd/system/logrotate.service||no|1||success
G|failed-web.service|Dec 13 11:58:01 app[8123]: bind: address already in use (Address in use)
G|failed-web.service|Dec 13 11:58:02 app[8123]: FATAL: could not bind to 0.0.0.0:8080, exiting
G|looping-svc.service|Dec 13 11:41:33 app[4567]: upstream connect failed, restarting
M|logrotate.timer|logrotate|active|enabled|2026-12-14 00:00:00 UTC|2026-12-13 00:00:01 UTC|logrotate.service|daily|Daily rotation of log files
M|apt-daily.timer|apt-daily|active|enabled|2026-12-14 06:12:44 UTC|2026-12-13 06:10:02 UTC|apt-daily.service|daily|Daily apt download activities
M|backup-toolbox.timer|backup-toolbox|inactive|disabled|||backup-toolbox.service|*-*-* 02:30:00|Nightly backup of the shop database
M|failed-timer.timer|failed-timer|failed|enabled|2026-12-14 00:05:00 UTC||failed-timer.service|5min|Flapping job that runs every 5 minutes
Z|24.531s|Startup finished in 2.101s (kernel) + 3.400s (initrd) + 19.030s (userspace)
K|docker.socket|socket|active|running|enabled|/run/docker.sock (Stream)|docker.service|3|0|/usr/lib/systemd/system/docker.socket|Docker Socket for the API
K|sshd.socket|socket|active|listening|enabled|0.0.0.0:22 (Stream); [::]:22 (Stream); /run/a/very/long/path/that/has/to/be/cut/somewhere/in/the/pane.sock (Datagram)|sshd.service|0|12|/usr/lib/systemd/system/sshd.socket|OpenSSH socket
K|finger.socket|socket|inactive|dead|disabled|[::]:79 (Stream)||0|0|/etc/systemd/system/finger.socket|One instance per connection
K|watch-inbox.path|path|failed|failed|enabled|/srv/inbox (DirectoryNotEmpty)|myapp.service|||/etc/systemd/system/watch-inbox.path|Starts the app when a file arrives
A|450ms|network-pre.target
A|3.210s|systemd-udevd.service
A|12.345s|nginx.service
A|38.900s|docker.service
EOF
	return 0
}

frames_states() {
	printf '%s\n' services failed timers boot sockets search noresults help settings \
		pending empty toast busy compact smallfull tiny missing
	((FR_QUICK)) && return 0
	printf '%s\n' svcown svcloop svcfail svcact svctpl svcmasked svclong \
		svcmust svcgone sockfail sockinst timerdis timerfail bootslow scope noteempty end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. services carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' services help
}

fr_svc_pick() { # f_idx value : select the row holding it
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
	fr_svc_systemd

	case $st in
	services | svcown | svcloop | svcact | svctpl | svcmasked | svclong | svcmust | svcgone | scope) SHEET=0 ;;
	failed | svcfail) SHEET=1 ;;
	timers | timerdis | timerfail) SHEET=2 ;;
	boot | bootslow) SHEET=3 ;;
	sockets | sockfail | sockinst) SHEET=4 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="docker"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-svc"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_svc_reset
		BK=pending
		LOADED=0
		;;
	missing)
		fr_svc_reset
		BK=none
		BK_NOTE="no systemctl on PATH"
		;;
	empty)
		V_UNIT=() V_NAME=() V_KIND=() V_ACT=() V_SUB=() V_BOOT=() V_DESC=() V_PID=()
		V_MEM=() V_CPU=() V_SINCE=() V_RST=() V_PATH=() V_DROP=() V_POL=() V_VEND=()
		V_EXTRA=() V_RES=() V_ORD=() FAIL_ORD=()
		G_UNIT=() G_TEXT=()
		T_UNIT=() T_NAME=() T_ACT=() T_BOOT=() T_NEXT=() T_LAST=() T_TRIG=() T_CAL=() T_DESC=()
		A_TIME=() A_UNIT=() A_MS=()
		K_UNIT=() K_KIND=() K_ACT=() K_SUB=() K_BOOT=() K_WHAT=() K_RUNS=() K_CON=() K_ACC=() K_PATH=() K_DESC=()
		BOOT_TOTAL=""
		;;
	noteempty)
		V_UNIT=() V_NAME=() V_KIND=() V_ACT=() V_SUB=() V_BOOT=() V_DESC=() V_PID=()
		V_MEM=() V_CPU=() V_SINCE=() V_RST=() V_PATH=() V_DROP=() V_POL=() V_VEND=()
		V_EXTRA=() V_RES=() V_ORD=() FAIL_ORD=()
		BK_NOTE="the user manager is unreachable — S switches scope"
		;;
	toast)
		TOAST="✔ nginx restarted"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="reading services…"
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
	scope) SCOPE=user ;;
	end) SHEET=3 ;;
	esac

	build_list

	case $st in
	svcown) fr_svc_pick 3 ;;
	svcloop) fr_svc_pick 6 ;;
	svcfail) fr_svc_pick 5 ;;
	svcact) fr_svc_pick 10 ;;
	svctpl) fr_svc_pick 7 ;;
	svcmasked) fr_svc_pick 8 ;;
	svclong) fr_svc_pick 9 ;;
	svcmust) fr_svc_pick 4 ;;
	svcgone) fr_svc_pick 14 ;;
	sockets) fr_svc_pick 1 ;;
	sockinst) fr_svc_pick 2 ;;
	sockfail) fr_svc_pick 3 ;;
	timerdis) fr_svc_pick 2 ;;
	timerfail) fr_svc_pick 3 ;;
	bootslow) fr_svc_pick 3 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
