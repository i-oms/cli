# frames.sh — the apps tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: nothing here
# may run pm2, supervisorctl, sudo or any other command, and nothing may write
# outside the harness scratch folder. See CONTRIBUTING.md "Frame check".
# The rows are lines of scan_job, recorded from pm2 7.1.4 and supervisor 4.2.5
# (tools/apps/PLAN.md), with a few long and odd names added.

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="APP MANAGER"
	TUI_DWG="APP-030"
	SUDO=""
	return 0
}

fr_apps_fixture() {
	LOADED=1
	JOB=""
	scan_apply <<'EOF'
X|root|systemd||0|
M|pm2|root|/root/.pm2|7.1.4|4248|up|/usr/local/bin/pm2||
M|pm2|bob|/home/bob/.pm2|7.1.4|4409|denied|/usr/local/bin/pm2|bob|only bob may ask it (S asks as root)
M|sup|root|/etc/supervisor/supervisord.conf||4626|up|/usr/bin/supervisorctl||
M|srv|||||up|||app servers nobody restarts: seen by their processes, read-only
A|0|web|online||6|287|1.4|187244|3|3|cluster|root|/srv/web|3000|||1||/srv/web/server.js
A|0|worker|online||1|97297|0.2|61684|1|1|fork|root|/srv/api||own||1||/srv/api/worker.js --api-key *** --port 1
A|0|flappy|looping||96|1|0.0|60672|1|1|fork|root|/||||1||/srv/api/slowcrash.js
A|0|api crash|errored|exit code 1|15||||1|0|fork|root|/srv/api||||1||/srv/api/crash.js
A|0|frame-fixture-a-very-long-app-name-that-must-clip-somewhere|online||0|12345678|100.0|9187244|64|64|cluster|a-long-service-user|/srv/frame-fixture/with/a/very/long/folder/name|127.0.0.1:18080 [::1]:18080 10.0.0.1:18443|module||1||/srv/frame-fixture/with/a/very/long/folder/name/node_modules/.bin/server --a-very-long-option=value --another-very-long-option=value
A|0|日本語|stopped||0||||1|0|fork|root|/srv/日本語||||1||/srv/日本語/サーバー.js
A|2|bad|fatal|Exited too quickly (process log may have details)|||||1|0|-|root||||/etc/supervisor/conf.d/site.conf|1||/bin/sh -c "echo dying; exit 3" --token ***
A|2|gsite|online|||452|0.2|79444|1|1|-|root|/srv/api|127.0.0.1:8001||/etc/supervisor/conf.d/site.conf|1|gunicorn, 2 workers|/usr/bin/gunicorn -w 2 -b 127.0.0.1:8001 --chdir /srv/api wsgi:app
A|2|multi|partial|2 of 3 run||416|0.0|6504|3|2|-|root||||/etc/supervisor/conf.d/site.conf|1||/bin/sh -c "while :; do echo 2; sleep 5; done"
A|2|pair:ga|not loaded||||||1|0|-|root||||/etc/supervisor/conf.d/grp.conf|1||/bin/sleep 1001
A|2|slow|stopped|Not started|||||1|0|-|bob||||/etc/supervisor/conf.d/site.conf|0||/bin/sleep 1000
A|3|puma api|online|||444|0.0|61784|1|1|-|root||127.0.0.1:9292||||puma, 2 workers|puma 5.6.5 (tcp://127.0.0.1:9292) [api]
I|0|0|5130|online|287|2|0.1|62476
I|0|1|5131|online|287|2|0.7|62644
I|0|4|5156|online|287|2|0.6|62124
I|1|5|5069|online|97297|1|0.2|61684
I|2|6|6493|looping|1|96|0|60672
I|3|7||errored||15||
I|4|8|7001|online|12345678|0|100.0|9187244
I|5|9||stopped||0||
I|6|bad||fatal||||
I|7|gsite|4632|online|452||0.2|29304
I|8|multi:multi_00|4748|online|416||0.0|1620
I|8|multi:multi_01||stopped||||
I|8|multi:multi_02|4751|online|416||0.0|1556
I|9|pair:ga||not loaded||||
I|10|slow||stopped||||
I|11|4657|4657|online|444||0.0|23336
G|0|0|out|/root/.pm2/logs/web-out-0.log
G|0|0|error|/root/.pm2/logs/web-error-0.log
G|1|0|out|/root/.pm2/logs/worker-out.log
G|6|2|out|/var/log/supervisor/bad-stdout---supervisor-xgr_thll.log
G|7|2|error|/var/log/supervisor/gsite-stderr---supervisor-xh_gaplx.log
G|4|0|out|/srv/frame-fixture/with/a/very/long/folder/name/frame-fixture-a-very-long-log-name.log
G||2|daemon|/var/log/supervisor/supervisord.log
G||0|daemon|/root/.pm2/pm2.log
H|0||523
H|2||452
B|0|daemon|pm2 daemon of root|running|g|pid 4248, pm2 7.1.4, folder /root/.pm2|
B|0|hook|boot hook of root|off|y|pm2-root.service is there, but switched off: nothing starts after a restart.|/etc/systemd/system/pm2-root.service
B|0|saved|saved list of root|out of date|y|web runs 3, 2 saved; flappy is not saved; api crash is saved, but gone. After a restart the saved list counts, not this one.|
B|1|daemon|pm2 daemon of bob|not read|y|only bob may ask it (S asks as root)|
B|2|daemon|supervisord|running|g|pid 4626 of root, config /etc/supervisor/supervisord.conf|
B|2|hook|supervisord at boot|on|g|supervisor.service starts it, and it starts every program with autostart=true.|supervisor.service
C|2|main|/etc/supervisor/supervisord.conf|245401804 1178|
C|2|include|/etc/supervisor/conf.d/grp.conf|2197456465 165|ga, gb, group:pair
C|2|include|/etc/supervisor/conf.d/site.conf||gsite, multi, bad, slow
C|0|ecosystem|/srv/web/ecosystem.config.js|2671948488 329|web
K|/root/.pm2/logs/web-out-0.log|204800
K|/root/.pm2/logs/web-error-0.log|0
K|/root/.pm2/logs/worker-out.log|4
K|/var/log/supervisor/gsite-stderr---supervisor-xh_gaplx.log|512
K|/srv/frame-fixture/with/a/very/long/folder/name/frame-fixture-a-very-long-log-name.log|31457280
K|/var/log/supervisor/supervisord.log|8
K|/root/.pm2/pm2.log|40
EOF
}

frames_states() {
	printf '%s\n' apps logs config startup search noresults help settings pending missing empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' broken longname cjk partial server end
}

frames_deep() {
	printf '%s\n' apps help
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
	DENSITY=auto
	FRAME_CLEAR=0
	FR_COLS=""
	FR_ROWS=""
	BG_PID=0
	BUSY_MSG=""
	fr_apps_fixture

	case $st in
	logs) SHEET=1 ;;
	config) SHEET=2 ;;
	startup) SHEET=3 ;;
	search)
		SEARCHING=1
		QUERY="pm2"
		;;
	noresults)
		SEARCHING=1
		QUERY="zzzz-no-app"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending | missing)
		scan_apply <<<"X|root|systemd||"
		[[ $st == missing ]] || LOADED=0
		;;
	empty)
		scan_apply <<'EOF'
X|root|systemd||
M|pm2|root|/root/.pm2||4248|up|/usr/local/bin/pm2||
EOF
		;;
	toast)
		TOAST="✔ web started"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		BUSY_MSG="asking pm2 and supervisord…"
		JOB=scan
		;;
	compact) DENSITY=compact ;;
	smallfull)
		# Comfortable at a size below 64x16: the full-layout notice.
		DENSITY=comfortable
		FR_COLS=50
		FR_ROWS=10
		;;
	tiny)
		FR_COLS=32
		FR_ROWS=6
		;;
	esac

	build_list
	case $st in
	broken) fr_apps_sel 3 ;;
	longname) fr_apps_sel 4 ;;
	cjk) fr_apps_sel 5 ;;
	partial) fr_apps_sel 8 ;;
	server) fr_apps_sel 11 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}

fr_apps_sel() { # app index
	local i
	for ((i = 0; i < COUNT; i++)); do [[ ${F_IDX[$i]} == "$1" && ${F_DC[$i]} != h ]] && SEL=$i; done
	return 0
}
