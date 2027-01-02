# frames.sh — the cron tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the user
# crontab is classified by the tool's own scan_crontab loop (cl_parse,
# cl_warn, cl_sched_info and cl_log over a fixed text at a fixed clock),
# the system/timer/task rows are set directly, and nothing here runs
# crontab, systemctl or schtasks. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="CRON MANAGER"
	TUI_DWG="CRN-010"
	SUDO=""
	return 0
}

fr_cron_reset() {
	CT_RAW=() CT_ENV=() CT_USER="" CZ_KNOWN=0 AT_OK=1
	CAL_L=() CAL_C=() CAL_T=() CAL_P=()
	J_LN=() J_ST=() J_KIND=() J_SCHED=() J_CMD=() J_TAG=() J_DESC=() J_WORDS=()
	J_NEXT=() J_FREQ=() J_WARN=() J_CODE=() J_LOG=() J_REC=() J_RC=() J_RUN=() J_END=()
	J_PRE=() J_OPT=() J_DUR=() J_STRIP=() J_MISS=() J_MAT=() J_OLDMISS=() J_SKIP=() J_TOOK=() J_TZ=()
	S_FILE=() S_LN=() S_USER=() S_SCHED=() S_CMD=() S_ST=() S_KIND=() S_WORDS=()
	S_NEXT=() S_FREQ=() S_WARN=() S_CODE=()
	T_UNIT=() T_ACT=() T_NEXT=() T_LEFT=() T_LAST=() T_SCOPE=() T_CAL=() T_ST=()
	T_FILE=() T_RES=() T_BOOT=()
	W_NAME=() W_NEXT=() W_STATUS=() W_LAST=() W_RES=() W_AUTHOR=() W_RUN=()
	W_DIR=() W_CMT=() W_STATE=() W_USER=() W_SCHED=() W_START=() W_DAYS=()
	W_REPEAT=() W_SYS=() W_LOGON=()
	CT_STATE=ok CT_MSG=""
	CROND="" TM_BE=systemd WIN=1
	SHOW_MS=0
	CRON_ETC=/etc
	NOW_YMDHM="2026 12 13 12 00"
	ce_days 2026 12 13
	NOW_MIN=$((CE_DAYS * 1440 + 720))
	NOW_S=1798112521 # three hours after the first job's recorded end
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	return 0
}

# The scan_crontab loop over a fixed text (the same calls, the same order).
fr_cron_crontab() {
	local line i=0 desc="" haspath=0 st code
	while IFS= read -r line || [[ -n $line ]]; do
		CT_RAW+=("$line")
		cl_parse "$line" 0
		case $PL_KIND in
		blank) desc="" ;;
		comment)
			desc=${PL_EV#"${PL_EV%%[![:space:]]*}"}
			;;
		env)
			CT_ENV+=("$i	$PL_EN=$PL_EV")
			[[ $PL_EN == PATH ]] && haspath=1
			;;
		job | disabled | commented | bad)
			if [[ $PL_KIND == bad ]]; then
				st=bad code=r CL_WARN=$PL_ERR CI_WORDS="invalid: $PL_ERR" CI_NEXT="" CI_FREQ="-"
			else
				cl_warn "$PL_SCHED" "$PL_CMD" "$haspath"
				code=$CL_CODE
				cl_sched_info "$PL_SCHED"
				st=on
				if [[ $PL_KIND != job ]]; then
					st=off code=d
				fi
			fi
			cl_log "$PL_CMD"
			J_LN+=("$i") J_ST+=("$st") J_KIND+=("$PL_KIND") J_SCHED+=("$PL_SCHED")
			J_CMD+=("$PL_CMD") J_TAG+=("$PL_TAG") J_DESC+=("$desc") J_WORDS+=("$CI_WORDS")
			J_NEXT+=("$CI_NEXT") J_FREQ+=("$CI_FREQ") J_WARN+=("$CL_WARN")
			if ((${#J_REC[@]} == 0)); then # the first job is wrapped with everything, and failed
				code=r
				J_REC+=("/home/u/.local/state/cli-toolbox-cron/jobs-1000/20261224030000-12345") J_RC+=(failed)
				J_RUN+=("exit 2 · took 14s · 3h ago") J_END+=(1798101721)
				J_PRE+=("x") J_OPT+=("20261224030000-12345 lock tmo=5400 log=512 ping")
				J_DUR+=("12 11 14 - 12 13 40 12 9 14") J_STRIP+=(gggygggrgr) J_MISS+=(2) J_MAT+=("2026-12-13 02:30")
				J_OLDMISS+=(3) J_SKIP+=(1) J_TOOK+=(14) J_TZ+=("")
			elif ((${#J_REC[@]} == 1)); then # the second one has an earlier release's prefix and runs in another zone
				J_REC+=("/home/u/.local/state/cli-toolbox-cron/runs/20261224030000-9") J_RC+=(ok)
				J_RUN+=("exit 0 · took 1s · 4m ago") J_END+=(1798112281)
				J_PRE+=("x") J_OPT+=(old) J_DUR+=("") J_STRIP+=("") J_MISS+=(0) J_MAT+=("") J_OLDMISS+=(0) J_SKIP+=(0) J_TOOK+=(1)
				J_TZ+=("America/Argentina/ComodRivadavia")
			else
				J_PRE+=("") J_OPT+=("") J_DUR+=("") J_STRIP+=("") J_MISS+=(0) J_MAT+=("") J_OLDMISS+=(0) J_SKIP+=(0) J_TOOK+=("") J_TZ+=("")
				J_REC+=("") J_RC+=("") J_RUN+=("") J_END+=("")
			fi
			J_CODE+=("$code") J_LOG+=("$CL_LOG")
			desc=""
			;;
		esac
		i=$((i + 1))
	done <<'EOF_CRONTAB'
# Shop jobs (managed below)
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
SHELL=/bin/bash
MAILTO=ops-team@shop.example.com,second-address@shop.example.com
CRON_TZ=America/Argentina/ComodRivadavia
DEPLOY_TOKEN=not-shown-anywhere
# nightly backup of the shop database
30 2 * * * /usr/local/bin/shop-backup.sh >> /var/log/shop-backup.log 2>&1 # shop-backup
*/15 * * * * curl -fsS https://health.internal/ping >/dev/null
#~ 0 5 * * 1 /usr/bin/certbot renew --quiet # certbot-renew
# 0 4 * * * /usr/bin/logrotate /etc/logrotate.conf
0 0 1 * * cd /srv/www && php artisan schedule:run >> /var/log/scheduler.log 2>&1 # every-month
61 * * * * /bin/true
@reboot /usr/local/bin/start-tunnel.sh # boot-tunnel
45 3 * * 0 /opt/scripts/weekly-report.sh % prod
0 9-17 * * 1-5 /usr/bin/php /srv/api/artisan schedule:run
# deploy hook
*/5 11-13 * * * /usr/bin/run-parts /etc/cron.quarterly
EOF_CRONTAB
	return 0
}

fr_cron_days() { # the busy-hours map
	local d
	CAL_L=() CAL_C=() CAL_T=()
	for d in "Sun 13" "Mon 14" "Tue 15" "Wed 16" "Thu 17" "Fri 18" "Sat 19"; do
		CAL_L+=("$d") CAL_C+=(dgyrgggddyyrrrgggddddddg) CAL_T+=("0 1 2 4 1 1 1 0 0 3 3 5 6 4 1 1 1 0 0 0 0 0 0 1")
	done
	CAL_P=("3${US}03:00${US}Sun Mon${US}shop-backup, logrotate, certbot")
}

fr_s_add() { # file ln user sched cmd st kind
	local i=${#S_FILE[@]}
	cl_sched_info "$4"
	S_FILE[i]=$1 S_LN[i]=$2 S_USER[i]=$3 S_SCHED[i]=$4 S_CMD[i]=$5 S_ST[i]=$6
	S_KIND[i]=$7 S_WORDS[i]=$CI_WORDS S_NEXT[i]=$CI_NEXT S_FREQ[i]=$CI_FREQ
	S_WARN[i]="" S_CODE[i]=g
	[[ $6 == off ]] && S_CODE[i]=d
	[[ $6 == bad ]] && S_CODE[i]=r
}

fr_t_add() { # unit act next left last scope cal st file res boot
	local i=${#T_UNIT[@]}
	T_UNIT[i]=$1 T_ACT[i]=$2 T_NEXT[i]=$3 T_LEFT[i]=$4 T_LAST[i]=$5 T_SCOPE[i]=$6
	T_CAL[i]=$7 T_ST[i]=$8 T_FILE[i]=$9 T_RES[i]=${10} T_BOOT[i]=${11}
}

# name next status last res author run dir cmt state user sched start days repeat sys logon
fr_w_add() {
	local i=${#W_NAME[@]}
	W_NAME[i]=$1 W_NEXT[i]=$2 W_STATUS[i]=$3 W_LAST[i]=$4 W_RES[i]=$5 W_AUTHOR[i]=$6
	W_RUN[i]=$7 W_DIR[i]=$8 W_CMT[i]=$9 W_STATE[i]=${10} W_USER[i]=${11} W_SCHED[i]=${12}
	W_START[i]=${13} W_DAYS[i]=${14} W_REPEAT[i]=${15} W_SYS[i]=${16} W_LOGON[i]=${17}
}

fr_cron_linux() {
	fr_cron_reset
	fr_cron_crontab
	fr_cron_days

	fr_s_add /etc/crontab 12 root "*/30 * * * *" "/usr/sbin/run-parts --report /etc/cron.hourly" "" line
	fr_s_add /etc/cron.d/certbot 3 root "0 */12 * * *" "certbot -q renew" "" line
	fr_s_add /etc/cron.d/shop-backup 8 www-data "15 3 * * *" "/srv/www/backup.sh" off line
	fr_s_add /etc/cron.daily/apt-compat -1 "" "" "" off script
	fr_s_add /etc/cron.d/badjob 5 root "99 * * * *" "/bin/false" bad line
	fr_s_add /etc/cron.d/shadow-job 2 root "0 1 * * *" "/usr/local/bin/shadow-job.sh" noread line
	fr_s_add /etc/cron.daily/logrotate -1 "" "" "" "" script
	CROND=running

	fr_t_add logrotate.timer logrotate.service "2026-12-14 00:00:00" "12h left" \
		"2026-12-13 00:00:01" system daily active /usr/lib/systemd/system/logrotate.timer success enabled
	fr_t_add apt-daily.timer apt-daily.service "2026-12-14 06:12:44" "18h left" \
		"2026-12-13 06:10:02" system daily active /usr/lib/systemd/system/apt-daily.timer "" enabled
	fr_t_add my-backup.timer my-backup.service "" "" "2026-12-13 02:30:05" system \
		"*-*-* 02:30:00" inactive /etc/systemd/system/my-backup.timer failed disabled
	fr_t_add cleanup.timer cleanup.service "2026-12-14 04:00:00" "16h left" \
		"2026-12-13 04:00:00" user "*-*-* 04:00:00" active /home/dev/.config/systemd/user/cleanup.timer success enabled

	fr_t_add "at 12" www-data "2026-12-14 09:00" "" "" at once active "" "" ""
	fr_t_add "anacron cron.daily" "run-parts --report /etc/cron.daily" "2026-12-12" overdue "2026-12-11" anacron \
		"every day, 5 min after start" active /etc/anacrontab "" ""

	fr_w_add '\Shop\NightlyBackup' "12/14/2026 2:30:00 AM" Ready "12/13/2026 2:30:01 AM" 0 \
		"DESKTOP-DEV\\dev" "C:\\tools\\shop-backup.cmd" "C:\\tools" "Nightly shop backup" Enabled \
		"DESKTOP-DEV\\dev" Daily "12/1/2026" "Every day" Disabled 0 "Interactive only"
	fr_w_add '\Microsoft\Windows\Defrag\ScheduledDefrag' "12/14/2026 1:00:00 AM" Ready \
		"267008" 267008 "NT AUTHORITY\\SYSTEM" "defrag.exe" "SYSTEM\32" "" Enabled \
		"SYSTEM" "Weekly, Daily" "1/1/2020" "Every 1 week(s) on SUN" Disabled 1 "Run whether user is logged on or not"
	fr_w_add '\Shop\OldTask' "N/A" Ready "12/1/2026 3:00:00 AM" 1 \
		"DESKTOP-DEV\\dev" "C:\\tools\\old.cmd" "N/A" "" Disabled \
		"DESKTOP-DEV\\dev" "Daily" "11/1/2026" "Every 1 day(s)" Disabled 0 "Interactive only"
	return 0
}

frames_states() {
	printf '%s\n' crontab env system timers windows search noresults help settings \
		pending empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' joboff jobcommented jobbad jobreboot jobwarn jobold otheruser envsecret timerat timeranacron syspaused \
		sysscript sysexec sysbad sysnoread timerdis timeruser windis winsys \
		noct ctdenied nowin end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. crontab carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' crontab help
}

fr_cron_pick() { # f_idx value : select the row holding it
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
	fr_cron_linux

	case $st in
	crontab | joboff | jobcommented | jobbad | jobreboot | jobwarn | jobold | env | envsecret) SHEET=0 ;;
	otheruser) CT_USER=a-rather-long-account-name ;;
	system | syspaused | sysscript | sysexec | sysbad | sysnoread) SHEET=1 ;;
	timers | timerdis | timeruser | timerat | timeranacron) SHEET=2 ;;
	windows | windis | winsys) SHEET=3 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="backup"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-job"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_cron_reset
		CT_STATE=pending
		LOADED=0
		;;
	empty)
		J_LN=() J_ST=() J_KIND=() J_SCHED=() J_CMD=() J_TAG=() J_DESC=() J_WORDS=()
		J_NEXT=() J_FREQ=() J_WARN=() J_CODE=() J_LOG=() J_REC=() J_RC=() J_RUN=() J_END=()
		J_PRE=() J_OPT=() J_DUR=() J_STRIP=() J_MISS=() J_MAT=() J_OLDMISS=() J_SKIP=() J_TOOK=() J_TZ=()
		CT_RAW=() CT_ENV=()
		CT_STATE=ok
		;;
	noct)
		J_LN=() J_ST=() J_KIND=() J_SCHED=() J_CMD=() J_TAG=() J_DESC=() J_WORDS=()
		J_NEXT=() J_FREQ=() J_WARN=() J_CODE=() J_LOG=() J_REC=() J_RC=() J_RUN=() J_END=()
		J_PRE=() J_OPT=() J_DUR=() J_STRIP=() J_MISS=() J_MAT=() J_OLDMISS=() J_SKIP=() J_TOOK=() J_TZ=()
		CT_RAW=() CT_ENV=()
		CT_STATE=none
		;;
	ctdenied)
		J_LN=() J_ST=() J_KIND=() J_SCHED=() J_CMD=() J_TAG=() J_DESC=() J_WORDS=()
		J_NEXT=() J_FREQ=() J_WARN=() J_CODE=() J_LOG=() J_REC=() J_RC=() J_RUN=() J_END=()
		J_PRE=() J_OPT=() J_DUR=() J_STRIP=() J_MISS=() J_MAT=() J_OLDMISS=() J_SKIP=() J_TOOK=() J_TZ=()
		CT_RAW=() CT_ENV=()
		CT_STATE=denied
		CT_MSG="crontab: /var/spool/cron: Permission denied"
		;;
	nowin)
		SHEET=3
		W_NAME=() W_NEXT=() W_STATUS=() W_LAST=() W_RES=() W_AUTHOR=() W_RUN=()
		W_DIR=() W_CMT=() W_STATE=() W_USER=() W_SCHED=() W_START=() W_DAYS=()
		W_REPEAT=() W_SYS=() W_LOGON=()
		;;
	toast)
		TOAST="✔ job paused — shop-backup"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="reading schedules…"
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
	winsys) SHOW_MS=1 ;;
	end) SHEET=3 ;;
	esac

	build_list

	case $st in
	joboff) fr_cron_pick 2 ;;
	jobold) fr_cron_pick 1 ;;
	env) fr_cron_pick $((ENV0 + 3)) ;;
	envsecret) fr_cron_pick $((ENV0 + 4)) ;;
	timerat) fr_cron_pick 4 ;;
	timeranacron) fr_cron_pick 5 ;;
	jobcommented) fr_cron_pick 3 ;;
	jobbad) fr_cron_pick 5 ;;
	jobreboot) fr_cron_pick 6 ;;
	jobwarn) fr_cron_pick 7 ;;
	syspaused) fr_cron_pick 2 ;;
	sysscript) fr_cron_pick 3 ;;
	sysexec) fr_cron_pick 6 ;;
	sysbad) fr_cron_pick 4 ;;
	sysnoread) fr_cron_pick 5 ;;
	timerdis) fr_cron_pick 2 ;;
	timeruser) fr_cron_pick 3 ;;
	windis) fr_cron_pick 2 ;;
	winsys) fr_cron_pick 1 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
