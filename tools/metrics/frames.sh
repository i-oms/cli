# frames.sh — the metrics tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: scan lines as
# scan_job prints them go through the real scan_apply; nothing is measured.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="METRICS"
	TUI_DWG="MET-037"
	return 0
}

fr_rows() { # [recorder: on|off]
	local w sp="" i
	for ((i = 0; i < 48; i++)); do if ((i < 9)); then sp+="- "; else sp+="$((i * 137 % 1000)) "; fi; done
	{
		printf 'F|rec|%s\nF|every|1\nF|age|%s\nF|samples|1321\n' "${1:-on}" "${2:-20}"
		cat <<EOF
Y|0|group|PROCESSOR|||h||
Y|0|now|CPU busy|cpu.busy|97%|r||
Y|0|now|CPU waiting for disk|cpu.iowait|21%|y||
Y|0|now|Load, 1 min|load1|12.82|d||
Y|0|group|MEMORY|||h||
Y|0|now|Memory used|mem.used|68%|g||
Y|0|group|BUSIEST PROGRAMS (% OF ONE PROCESSOR)|||h||
Y|0|proc|日本語プログラム|812|227%|y||1935M of memory · 28 processes
Y|0|proc|a-program-with-a-rather-long-name-indeed|90211|3%|d||98M of memory · PID 90211
Y|0|group|NETWORK|||h||
Y|0|now|MediaTek Wi-Fi 6E MT7902 Wireless LAN Card received|net.in:wifi|847K/s|d||
EOF
		for w in 1 2 3; do
			cat <<EOF
Y|$w|group|PROCESSOR|||h||
Y|$w|series|CPU busy|cpu.busy|28%|g|1.0%;28%;56%;60%;Mon 12-28 12:19;29%;1321;55%;${sp% }|now 29%, 95% of the time below 56%, highest 60% (Mon 12-28 12:19)
Y|$w|group|VOLUMES|||h||
Y|$w|series|/srv/a very long mountpoint 日本語 name|vol:/srv/x|96%|r|94%;96%;100%;100%;Mon 12-28 12:19;100%;12;99%;${sp% }|now 100%, 95% of the time below 100%, highest 100% (Mon 12-28 12:19)
Y|$w|group|NETWORK|||h||
Y|$w|series|eth0 received|net.in:eth0|486K/s|d|0B/s;486K/s;930K/s;976K/s;Mon 12-28 12:19;512K/s;1321;940K/s;${sp% }|now 512K/s, 95% of the time below 930K/s, highest 976K/s (Mon 12-28 12:19)
EOF
		done
		cat <<EOF
Y|4|fit|/|94.0|full in 5 days|y|89G of 95G;1.101;99;335;5|
Y|4|fit|/srv/a very long mountpoint 日本語 name|99.2|full today|r|89T of 95T;12.250;99;335;0|counted since 2026-12-20 03:12, when it fell by more than 10 points
Y|4|fit|/home|60.0|not filling up|g|60G of 100G;-0.273;12;335;-1|
Y|4|fit|/new|34.0|too early|d|34G of 100G;-;-;3;-|needs a day of samples, has 3 h
Y|5|group|BUSIEST MINUTE OF EACH HOUR|||h||
Y|5|minute|Tue 12-29 07:03|1798527780|98%|r|62.0|postgres 227%, 日本語プログラム 31%, a-program-with-a-rather-long-name-indeed 3%
Y|5|minute|Tue 12-29 06:53|1798527180|1.0%|g|62.0|nothing above 1%
Y|6|rec|Recorder|on|${1:-on}|g|1|every 1 minute · t switches it off, e changes how often
Y|6|none|Last sample||20s ago|g||2026-12-29 07:05
Y|6|none|Kept so far||4096K|d||52 files since 2026-11-20, in /opt/toolbox/tools/metrics/state
Y|6|group|TAKE IT ELSEWHERE|||h||
Y|6|csv|CSV||export|d||for a spreadsheet: x, or --csv SERIES RANGE
Y|6|prom|Prometheus||show|d||text format for the node exporter: --prom FILE, or --sample --prom FILE from cron
EOF
	} >"${TMPDIR:-/tmp}/metrics-frames.$$"
	scan_apply <"${TMPDIR:-/tmp}/metrics-frames.$$"
	rm -f -- "${TMPDIR:-/tmp}/metrics-frames.$$"
}

frames_states() {
	printf '%s\n' now day month forecast programs recorder search noresults help settings empty loading busy compact smallfull tiny badge
	((FR_QUICK)) && return 0
	printf '%s\n' week off stopped nowname daylong fitlong toast
}

frames_deep() { printf '%s\n' day forecast help; }

frames_apply() { # STATE
	local st=$1
	SHEET=0 SEL=0 OFF=0
	QUERY="" SEARCHING=0 HELP=0 SETTINGS=0 SET_ROW=0
	TOAST="" TOASTC="" TOAST_ACK=""
	DENSITY=auto FRAME_CLEAR=0 FR_COLS="" FR_ROWS=""
	BG_PID=0 JOB="" BUSY_MSG="" BUSY_PCT=-1
	case $st in off) fr_rows off ;; stopped) fr_rows on 9000 ;; *) fr_rows ;; esac
	case $st in
	nowname) SEL=6 ;;
	day) SHEET=1 SEL=1 ;;
	daylong) SHEET=1 SEL=3 ;;
	week) SHEET=2 SEL=5 ;;
	month) SHEET=3 SEL=1 ;;
	compact) SHEET=1 SEL=1 DENSITY=compact ;;
	forecast) SHEET=4 ;;
	fitlong) SHEET=4 SEL=1 ;;
	programs) SHEET=5 SEL=1 ;;
	recorder | off | stopped) SHEET=6 ;;
	search) SHEET=1 SEARCHING=1 QUERY="eth" ;;
	noresults) SEARCHING=1 QUERY="zzzz-none" ;;
	help) HELP=1 ;;
	settings) SETTINGS=1 SET_ROW=1 ;;
	empty) scan_apply </dev/null ;;
	loading)
		scan_apply </dev/null
		LOADED=0 BG_PID=$$ JOB=scan BUSY_MSG="measuring for a second…"
		;;
	busy) BG_PID=$$ JOB=scan BUSY_MSG="measuring for a second…" ;;
	toast) TOAST="no scheduler here: run metrics --sample from what you have, every minute" TOASTC=$RE ;;
	badge) UPD_BADGE="v1.9.9" ;;
	smallfull) DENSITY=comfortable FR_COLS=50 FR_ROWS=10 ;;
	tiny) FR_COLS=32 FR_ROWS=6 ;;
	esac
	build_list
	return 0
}
