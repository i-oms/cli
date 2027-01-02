# frames.sh — the health tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the fixtures
# feed `hl_apply` synthetic collector lines and never run a probe, write state
# or read the developer's checks.conf / custom.conf. See CONTRIBUTING.md
# "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="HEALTH"
	TUI_DWG="HLT-020"
	SUDO=""
	HEALTH_OS=linux
	return 0
}

# The fixture run: a full collector result, built with the same hl_apply /
# hl_eval path a real scan uses, so every row, meter, ruler and sparkline is
# drawn exactly as the tool would draw it.
fr_health_fixture() {
	local k
	HL_OS=linux
	hl_defaults
	HL_NET=0
	HL_AUTO=60
	HL_EVERY=15
	HL_HCAP=2000
	HL_DNS_NAME=example.com
	HL_OUT=1.1.1.1:443
	HL_NOW=1797163200 # 2026-12-13 12:00 UTC, fixed so the frames are stable
	HL_TODAY=$((HL_NOW / 86400))
	dt_to_iso "$HL_TODAY"
	HL_ISO=$DT
	HL_OSNAME=Linux
	HL_KERNEL=6.8.0-45-generic
	HL_TRUST=ok
	HL_HOOK="mail -s health ops@example.com"
	HL_TAG=cli-toolbox-health-check
	HL_RUN_AT=$((HL_NOW - 900))
	SCHED_ST=on
	H_N=42

	# One check off, two overrides and one mute: the CHECKS sheet then has
	# every row kind, and the muted finding stays visible on the overview.
	hl_kidx updates && C_ON[KI]=0
	O_ID=(disk disk certs)
	O_INST=(/home /tmp api.example.com)
	O_WARN=(80 90 30)
	O_CRIT=(95 95 5)
	MU_ID=(memory)
	MU_INST=("*")
	MU_UNTIL=("2026-12-31")
	MU_NOTE=("known leak")
	BAD_LINE=("check|no_such|on|1|2")
	BAD_WHY=("unknown check \"no_such\"")

	U_NAME=(api-health cert-expiry deploy-hook)
	U_KIND=(cmd tls notify)
	U_EXP=("exit=0" "days=30" "")
	U_TMO=(10 10 60)
	U_SEV=(warn crit info)
	U_TGT=("curl -fsS http://127.0.0.1:8080/health" "example.com:443" "mail -s health ops@example.com")
	U_ON=(1 1 1)
	UBAD_LINE=("broken-check|cmd|exit=0")
	UBAD_WHY=("a custom check needs six columns")

	hl_apply <<'EOF'
B|1797163200|linux||
M|load||124|1.24 of 4 cores|Find what is busy on the proc tool's TOP sheet.|
M|memory||91|14.5G of 16G|See the biggest processes in proc; add memory or stop a service.|
M|swap||35|700M of 2G|Find the process that grew.|
M|disk|/|72|118G of 164G|Free space with the disk tool: caches, large files, duplicates.|
M|disk|/home|96|402G of 419G|Free space with the disk tool: caches, large files, duplicates.|
M|inodes|/|43|1.1M of 2.6M|Look for folders with huge numbers of files.|
M|mounts||0|all mounted|Check dmesg for I/O errors; fsck the volume; mount -a for missing ones.|
M|services||2|2 failed|Read the journal and restart them in the services tool.|
M|zombies||6|6 zombies|A few are harmless; many point at a broken parent process.|
M|hog_mem||44|postgres 44%|Restart or limit it when it keeps growing.|
M|hog_cpu||12|node 12%|Check whether it is supposed to be that busy.|
M|timesync||1|synchronized|Linux: timedatectl set-ntp true (or chrony).|
M|updates||63|63 pending|Install them with the package manager.|
M|updates_sec||2|2 security|Install them soon; then check "Reboot required".|
M|reboot||0|not required|Plan a restart.|
M|uptime||212|212 days|Restart during a maintenance window.|
M|certs|example.com|12|expires 2026-12-25|Renew in the ssl tool; check why auto-renew did not run.|
M|certs|api.example.com|18|expires 2026-12-31|Renew in the ssl tool; check why auto-renew did not run.|
M|firewall||1|ufw active|Turn it on in the firewall tool (it guards the SSH session).|
M|sshd||0|hardened|Set PermitRootLogin prohibit-password and PasswordAuthentication no once keys work.|
M|ports||3|3 risky listeners|Bind them to 127.0.0.1 or block them in the firewall.|
M|docker||0|0 problems|Read their logs in the docker tool.|
M|backup|db|20|20h ago|Open the backup tool: read the log, run the job.|
M|backup|files|170|170h ago|Open the backup tool: read the log, run the job.|c
M|files||3|3%|9300 open of 300000|
M|conntrack||81|81%|212000 of 262144 connections|
M|smart||2|2 of 3|sdb: the drive says it is failing, sda: 3 unreadable sectors|c
M|raid||0|ok|md0: in sync|
M|temp|||none|no sensor here|n
M|eol||150|150d|free security updates until 2027-06-01 (eol.conf); paid or extended support until 2032-04-21|
M|trend|space /home|3|3d|/home is 96% full and grows 1.33 points a day (from the runs recorded here)|
M|drift||2|2 changed|Listening ports: tcp · 8080 · 0.0.0.0 added, Accounts: deploy removed|
M|backup|weekly|30|30h ago|Open the backup tool: read the log, run the job.|
M|tasks||0|ok|Open the cron tool and read the job's log.|
M|logins||24|24 failures|Normal on a public server; a burst is worth a look.|
M|accounts||9|9 days|Change the password or extend the account in the users tool.|
M|authkeys||2|2 weak|root (dsa), deploy (rsa 2048); not readable by this account: /home/alice/.ssh|c
M|sudoers||2|2|deploy (everything, no password), alice (full sudo)|
M|nopass||||/etc/shadow is readable by root only|u
M|sshperms||1|1 loose|id_rsa (-rw-r--r--)|
M|fail2ban||0|running|fail2ban is running|
M|custom|api-health|0|ok|exit 0 (expected exit 0)|
M|custom|cert-expiry|1|failed|the certificate of example.com:443 expires on 2026-12-22 (9 days; limit 30)|w
M|custom|shop||skipped|the network is down (see Outbound reachability): no HTTP answer from https://shop.example.com/|u
Z|done
EOF
	hl_eval

	# History: a series for the sparkline in the detail pane, a "since" row
	# for every finding that has one.
	H_KEY=(load memory "disk:/" certs:example.com custom:api-health)
	H_SINCE=($((HL_NOW - 7200)) $((HL_NOW - 86400)) $((HL_NOW - 3600)) $((HL_NOW - 172800)) $((HL_NOW - 600)))
	H_ST=(w c c w o)
	H_VALS=("101 98 104 110 106 118 124" "86 87 88 89 90 91" "71 72 73 74 72" "14 13 12" "0 0 1 0 0")
	# State strips (one cell per recorded run) and the runs' worst state.
	H_STR=(ggggyyy gggyyrrr ggyyrr yyyy ggggygg)
	HL_WSTR=gggyggyyyryyrrrr
	# Runs ok / known in 7 and 30 days, then the line through the last 14 days.
	H_FIRST=$((HL_NOW - 40 * 86400))
	H_NUM=("600 672 2800 2880 0 0 300 124" "0 672 90 2880 400 80 300 91" "672 672 2880 2880 1330 93 320 72" "0 672 0 2880 -1000 99 320 12" "670 672 2870 2880 0 0 300 0")

	# What the hook was told, a planned window, a runbook, the heartbeat.
	BK_ID=(disk) BK_INST=("*") BK_NAME=(disk-full)
	WN_WHAT=(disk,security) WN_FROM=($((HL_NOW + 7200))) WN_TO=($((HL_NOW + 14400))) WN_NOTE=("new disk array")
	TD_KEY=("disk:/home" memory) TD_SAID=(c o) TD_ST=(c c) TD_N=(9 1) TD_BAD=(9 1) TD_AT=($((HL_NOW - 7200)) 0) TD_WAIT=("" "")
	HB_SHOW="" HB_LAST=""

	# State changes, newest first.
	E_T=($((HL_NOW - 600)) $((HL_NOW - 3600)) $((HL_NOW - 7200)) $((HL_NOW - 86400)))
	E_KEY=(memory "disk:/" custom:api-health certs:example.com)
	E_FROM=(o w o w)
	E_TO=(w c w o)
	E_VAL=(88 96 1 20)
	return 0
}

fr_health_clear() {
	M_ID=() M_INST=() M_VAL=() M_TXT=() M_NOTE=() M_FLOOR=()
	R_ST=() R_MUTE=() R_W=() R_C=() ORD=()
	N_OK=0 N_WARN=0 N_CRIT=0 N_UNK=0 N_MUTED=0
	HL_WORST=o
	H_KEY=() H_SINCE=() H_ST=() H_VALS=() H_STR=() H_NUM=() H_FIRST=0 HL_WSTR=""
	E_T=() E_KEY=() E_FROM=() E_TO=() E_VAL=()
}

# Select a finding by its metric id and instance (the overview is reordered
# by state, so a row number is not stable across fixtures).
fr_health_sel_metric() {
	local i k
	for ((i = 0; i < ${#F_IDX[@]}; i++)); do
		k=${F_IDX[$i]}
		((k >= 0 && k < IX_CAT)) || continue
		[[ ${M_ID[$k]} == "$1" && ${M_INST[$k]} == "${2:-}" ]] && {
			SEL=$i
			return 0
		}
	done
	return 1
}

fr_health_sel_gi() { # a row index range / table index (checks, custom, history)
	local i
	for ((i = 0; i < ${#F_IDX[@]}; i++)); do
		[[ ${F_IDX[$i]} == "$1" ]] && {
			SEL=$i
			return 0
		}
	done
	return 1
}

frames_states() {
	printf '%s\n' overview checks custom history schedule search noresults help settings pending empty toast busy compact smallfull tiny hidden muted override mute badline security secfind hook untrusted event schedrun window winend winpast rules digest heartbeat pingfail prom trend linked held skipped smart
	((FR_QUICK)) && return 0
	printf '%s\n' warnfind okfind hidden-end end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. overview carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' overview help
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
	SHOW_HID=0
	SEC_ONLY=0
	LOADED=1
	JOB=""
	fr_health_fixture

	case $st in
	overview) SHEET=0 ;;
	checks) SHEET=1 ;;
	custom) SHEET=2 ;;
	history) SHEET=3 ;;
	schedule) SHEET=4 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="disk"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-check"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=3
		;;
	pending)
		LOADED=0
		fr_health_clear
		;;
	empty)
		fr_health_clear
		;;
	toast)
		TOAST="✔ memory muted until 2026-12-31"
		TOASTC=$YE
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="running the checks…"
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
	hidden) SHOW_HID=1 ;;
	security | secfind) SEC_ONLY=1 ;;
	untrusted)
		SHEET=2
		HL_TRUST=changed
		;;
	event) SHEET=3 ;;
	schedrun | winend | rules | digest | heartbeat | pingfail | prom) SHEET=4 ;;
	winpast)
		SHEET=4
		WN_FROM=($((HL_NOW - 7200))) WN_TO=($((HL_NOW - 60)))
		;;
	esac
	case $st in
	window | winend | held) # everything, on now
		WN_WHAT=("*") WN_FROM=($((HL_NOW - 600))) WN_TO=($((HL_NOW + 6600)))
		TD_WAIT=("held back, maintenance until 2026-12-13 13:50" "")
		;;
	rules) HL_HOLD=3 HL_RECOVER=1 HL_REMIND=24 ;;
	digest) HL_DIGEST="mon 08:00" ;;
	heartbeat) HB_SHOW="https://hc-ping.example.com/***" HB_LAST="$((HL_NOW - 840))|0" ;;
	pingfail) HB_SHOW="https://hc-ping.example.com/***" HB_LAST="$((HL_NOW - 840))|28" ;;
	prom) HL_PROM=/var/lib/prometheus/node-exporter/toolbox-health.prom ;;
	esac

	build_list
	case $st in
	muted) fr_health_sel_metric memory "" ;;
	secfind) fr_health_sel_metric authkeys "" ;;
	warnfind) fr_health_sel_metric logins "" ;;
	okfind) fr_health_sel_metric firewall "" ;;
	override) fr_health_sel_gi $((IX_OVER + 0)) ;;
	mute) fr_health_sel_gi $((IX_MUTE + 0)) ;;
	badline) fr_health_sel_gi $((IX_BAD + 0)) ;;
	hook) fr_health_sel_gi 2 ;;
	event) fr_health_sel_gi 1 ;;
	schedrun) fr_health_sel_gi 3 ;;
	winend | winpast) fr_health_sel_gi "$IX_WIN" ;;
	rules) fr_health_sel_gi 6 ;;
	digest) fr_health_sel_gi 7 ;;
	heartbeat | pingfail) fr_health_sel_gi 8 ;;
	prom) fr_health_sel_gi 9 ;;
	trend) fr_health_sel_metric trend "space /home" ;;
	linked) fr_health_sel_metric disk / ;;
	held) fr_health_sel_metric disk /home ;;
	skipped) fr_health_sel_metric custom shop ;;
	smart) fr_health_sel_metric smart "" ;;
	hidden-end)
		SHOW_HID=1
		build_list
		((COUNT > 0)) && SEL=$((COUNT - 1))
		;;
	end)
		((COUNT > 0)) && SEL=$((COUNT - 1))
		;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
