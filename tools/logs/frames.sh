# frames.sh — the logs tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: every row,
# meter and detail pane comes from the tool's own arrays, and nothing here
# runs a scanner, a pager, journalctl, docker or writes a file. The fake
# paths never touch the disk (S_RD is set directly, as a scan would).
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="LOGS MANAGER"
	TUI_DWG="LOG-019"
	SUDO=""
	return 0
}

# The fixed clock every age in the frames is measured against:
# 2026-12-13 12:00:00 UTC.
FR_LNOW=1797163200

fr_logs_reset() {
	NSRC=0
	S_KIND=() S_ID=() S_NAME=() S_KEY=() S_ORG=() S_ROOT=() S_LABEL=() S_BY=() S_MT=() S_MTS=()
	S_RN=() S_RBY=() S_ROT=() S_RD=() S_ST=() S_P1=() S_P2=() S_P3=() S_P4=() S_P5=() S_LR=()
	S_E1=() S_W1=() S_E24=() S_W24=() S_EFL=() S_LN=() S_L24=() S_HE=() S_HW=()
	S_ML=() S_ME=() S_SP=() S_JK=()
	SP_ORD=()
	V_NAME=() V_ST=() V_CONF=() V_TGT=() V_ERR=() J_FWD=""
	C_NAME=() C_EXPR=()
	I_NAME=() I_FROM=() I_TO=() I_SRC=() I_NOTE=() I_BAD=() I_LINE=()
	Q_NAME=() Q_SRC=() Q_MODE=() Q_WIN=() Q_SEV=() Q_THR=() Q_PAT=() Q_LAST=() Q_BAD=() Q_LINE=()
	Q_CH=() Q_QM=() Q_SCH=()
	AX_N=() AX_UN=() AX_BY=() AX_A=() AX_B=() AX_H=() AX_HE=() AX_C=() AX_TOP=()
	AC_STATE=done
	T_CNT=() T_SRC=() T_LVL=() T_C1=() T_FIRST=() T_LAST=() T_MSG=() T_EX1=() T_EX2=() T_HW=()
	G_FILE=() G_PATS=() G_FREQ=() G_ROT=() G_COMP=() G_SIZE=() G_AGE=() G_DEXT=()
	J_STATE=none J_NOTE="" J_USE=-1 J_MAXUSE="" J_KEEP="" J_RET="" J_STORE=""
	D_STATE=none
	LOADED=1
	ERR_STATE=done
	JOB=""
	RESUME=""
	DIRTY=0
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	SUDO_SCAN=0
	LG_ELEV=""
	COUNT_QI=-1
	SEL_SRC=0
	BK=linux
	SCAN_NOW=$FR_LNOW
	NOWL=$FR_LNOW
	TZOFF=0
}

fr_logs_push() { # kind id name -> FR_I, the new source's index
	src_add "$@"
	FR_I=$((NSRC - 1))
}

fr_logs_file() { # idx path name org root label bytes mtime mts rotn rotbytes
	local i=$1
	S_ID[i]=$2 S_NAME[i]=$3 S_ORG[i]=$4 S_ROOT[i]=$5 S_LABEL[i]=$6
	S_BY[i]=$7 S_MT[i]=$8 S_MTS[i]=$9 S_RN[i]=${10} S_RBY[i]=${11}
}

# The Linux data set: a busy web host. Every source kind is present, every
# sheet has rows in every state (errors, quiet, missing, no access, paused
# container), and two names are long enough to clip.
fr_logs_linux() {
	local now=$FR_LNOW i

	fr_logs_reset

	# WATCHED -------------------------------------------------------------
	fr_logs_push file /home/dev/app/logs/api.log api
	i=$FR_I
	S_ORG[i]=watchfile S_LABEL[i]=api
	fr_logs_file "$i" /home/dev/app/logs/api.log api watchfile "" api \
		8808038 $((now - 120)) "Dec 13 11:58" 2 1048576
	S_E1[i]=0 S_W1[i]=2 S_E24[i]=1 S_W24[i]=18 S_L24[i]=4200
	S_HE[i]="0 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 0 0 0 0 0 0 0 0"
	S_HW[i]="0 1 0 0 2 0 0 1 0 0 3 0 1 0 0 2 1 0 0 1 0 2 2 2"
	S_ROT[i]="524288${US}$((now - 86400))${US}0${US}/home/dev/app/logs/api.log.1"$'\n'
	S_ROT[i]+="524288${US}$((now - 172800))${US}1${US}/home/dev/app/logs/api.log.2.gz"$'\n'

	fr_logs_push file /srv/www/logs/app.log app.log
	i=$FR_I
	S_ORG[i]=watch S_ROOT[i]=/srv/www/logs S_LABEL[i]=www
	fr_logs_file "$i" /srv/www/logs/app.log app.log watch /srv/www/logs www \
		5347328 $((now - 3600)) "Dec 13 11:00" 0 0
	S_E1[i]=0 S_W1[i]=1 S_E24[i]=0 S_W24[i]=6

	# FILES ---------------------------------------------------------------
	fr_logs_push file /var/log/syslog syslog
	i=$FR_I
	fr_logs_file "$i" /var/log/syslog syslog "" "" "" \
		13002342 $((now - 180)) "Dec 13 11:57" 3 8493465
	S_E1[i]=2 S_W1[i]=4 S_E24[i]=90 S_W24[i]=210 S_LN[i]=500000 S_L24[i]=48000
	S_HE[i]="2 1 0 3 5 4 2 8 12 9 4 3 2 1 0 1 6 9 7 4 3 2 0 2"
	S_HW[i]="8 6 5 9 12 10 8 14 20 18 9 8 7 6 5 6 11 13 10 8 7 5 0 4"

	fr_logs_push file /var/log/auth.log auth.log
	i=$FR_I
	fr_logs_file "$i" /var/log/auth.log auth.log "" "" "" \
		2202009 $((now - 240)) "Dec 13 11:56" 2 1048576
	S_E1[i]=0 S_W1[i]=6 S_E24[i]=12 S_W24[i]=340

	fr_logs_push file /var/log/kern.log kern.log
	i=$FR_I
	fr_logs_file "$i" /var/log/kern.log kern.log "" "" "" \
		3565158 $((now - 300)) "Dec 13 11:55" 0 0
	S_E1[i]=0 S_W1[i]=0 S_E24[i]=0 S_W24[i]=0

	fr_logs_push file /var/log/nginx/access.log access.log
	i=$FR_I
	fr_logs_file "$i" /var/log/nginx/access.log access.log "" "" "" \
		1503238553 $((now - 20)) "Dec 13 11:59" 5 314572800
	S_E1[i]=3 S_W1[i]=120 S_E24[i]=120 S_W24[i]=2400 S_EFL[i]=u S_LN[i]=900000

	fr_logs_push file /var/log/nginx/error.log error.log
	i=$FR_I
	fr_logs_file "$i" /var/log/nginx/error.log error.log "" "" "" \
		25165824 $((now - 60)) "Dec 13 11:59" 1 2516582
	S_E1[i]=12 S_W1[i]=0 S_E24[i]=340 S_W24[i]=12

	# Long and CJK names: the row must clip, not overflow.
	fr_logs_push file /srv/backups/app-server-access-log-2026-12-13-very-long-name.log \
		app-server-access-log-2026-12-13-very-long-name.log
	i=$FR_I
	fr_logs_file "$i" /srv/backups/app-server-access-log-2026-12-13-very-long-name.log \
		app-server-access-log-2026-12-13-very-long-name.log "" "" "" \
		6291456 $((now - 7200)) "Dec 13 10:00" 0 0
	S_E1[i]=0 S_W1[i]=0 S_E24[i]=1 S_W24[i]=3

	fr_logs_push file "/srv/日本語/ログ/アプリ-ログ-ファイル-名前-が-とても-長い-ので-クリップ.log" \
		"アプリ-ログ-ファイル-名前-が-とても-長い-ので-クリップ.log"
	i=$FR_I
	fr_logs_file "$i" "/srv/日本語/ログ/アプリ-ログ-ファイル-名前-が-とても-長い-ので-クリップ.log" \
		"アプリ-ログ-ファイル-名前-が-とても-長い-ので-クリップ.log" "" "" "" \
		4299161 $((now - 1800)) "Dec 13 11:30" 1 524288
	S_E1[i]=0 S_W1[i]=0 S_E24[i]=2 S_W24[i]=8

	# A live file gone, its rotated copies still there.
	fr_logs_push file /var/log/app.log app.log
	i=$FR_I
	fr_logs_file "$i" /var/log/app.log app.log "" "" "" \
		-1 0 "" 4 5662310
	S_E1[i]="" S_W1[i]=""
	S_ROT[i]="2097152${US}$((now - 86400))${US}0${US}/var/log/app.log.1"$'\n'
	S_ROT[i]+="1572864${US}$((now - 172800))${US}1${US}/var/log/app.log.2.gz"$'\n'
	S_ROT[i]+="1048576${US}$((now - 259200))${US}1${US}/var/log/app.log.3.gz"$'\n'
	S_ROT[i]+="943718${US}$((now - 345600))${US}1${US}/var/log/app.log.4.gz"$'\n'

	# Root only: a plain user sees the size but not the file.
	fr_logs_push file /var/log/secure secure
	i=$FR_I
	fr_logs_file "$i" /var/log/secure secure "" "" "" \
		1258291 $((now - 900)) "Dec 13 11:45" 2 786432
	S_RD[i]=0 S_E1[i]="" S_W1[i]=""

	# The last hour per minute with a spike, and the fields of a JSON log.
	S_ML[0]="3 4 3 5 4 3 3 4 5 4 3 4 3 4 60 210 40 5 4 3"
	S_ME[0]="0 0 0 0 0 0 0 0 0 0 0 0 0 0 2 12 1 0 0 0"
	S_SP[0]="e 14 36 0" S_JK[0]="time level msg req.id status"

	# JOURNAL -------------------------------------------------------------
	fr_logs_push journal "" "journal (all units)"
	i=$FR_I
	S_BY[i]=364904448
	J_USE=364904448 J_MAXUSE=4G J_KEEP=1G J_RET=2weeks J_STORE=persistent J_NOTE=limited
	S_E1[i]=1 S_W1[i]=3 S_E24[i]=40 S_W24[i]=120

	fr_logs_push journal nginx.service nginx.service
	i=$FR_I
	S_BY[i]=-1
	S_E1[i]=0 S_W1[i]=2 S_E24[i]=9 S_W24[i]=30

	# DOCKER --------------------------------------------------------------
	fr_logs_push docker web web
	i=$FR_I
	S_ST[i]=running S_P1[i]=nginx:1.27 S_P2[i]=json-file
	S_P5[i]=/var/lib/docker/containers/3f8a1c/3f8a1c-json.log S_BY[i]=125829120
	S_E1[i]=0 S_W1[i]=0 S_E24[i]=0 S_W24[i]=2

	fr_logs_push docker db db
	i=$FR_I
	S_ST[i]=running S_P1[i]=postgres:16 S_P2[i]=local S_P3[i]=10m S_P4[i]=3
	S_P5[i]=/var/lib/docker/containers/9b2e44/9b2e44-json.log S_BY[i]=-1
	S_E1[i]=0 S_W1[i]=0 S_E24[i]=0 S_W24[i]=0

	fr_logs_push docker old-api old-api
	i=$FR_I
	S_ST[i]=exited S_P1[i]=node:22 S_P2[i]=json-file S_BY[i]=5242880
	S_E1[i]=0 S_W1[i]=0 S_E24[i]=0 S_W24[i]=0

	# EVENT LOG (shown on the Windows and macOS sweeps too; a synthetic host
	# only has to get every branch of the detail pane onto the screen).
	fr_logs_push event System System
	i=$FR_I
	S_P1[i]=true S_P2[i]=67108864 S_P3[i]="overwrite oldest" S_P4[i]=1200
	S_P5[i]=ok S_BY[i]=33554432 S_MT[i]=$((now - 600))
	S_E1[i]=0 S_W1[i]=1 S_E24[i]=4 S_W24[i]=20

	fr_logs_push event Security Security
	i=$FR_I
	S_P1[i]=false S_P2[i]=20971520 S_P3[i]="keep (no overwrite)" S_P4[i]=500
	S_P5[i]=denied S_BY[i]=-1 S_RD[i]=0
	S_E1[i]="" S_W1[i]=""

	fr_logs_push kernel "" "kernel log"
	i=$FR_I
	S_P1[i]=dmesg
	S_E1[i]=2 S_W1[i]=0 S_E24[i]=3 S_W24[i]=1

	# logrotate stanzas: one covering three syslog files, one for nginx.
	G_FILE=(/etc/logrotate.conf /etc/logrotate.d/nginx)
	G_PATS=("/var/log/syslog $PS /var/log/auth.log $PS /var/log/kern.log" "/var/log/nginx/*.log")
	G_FREQ=(weekly daily) G_ROT=(4 14) G_COMP=(1 1)
	G_SIZE=("" "") G_AGE=("4weeks" "") G_DEXT=(0 0)

	# Top repeated messages, most frequent first.
	T_CNT=(184 96 63 40 12 3)
	T_SRC=(6 5 3 2 0 18)
	T_LVL=(e e w w w e)
	T_C1=(12 3 2 0 0 2)
	T_HW=(0 0 0 0 0 1)
	T_FIRST=($((now - 79200)) $((now - 6000)) $((now - 43000)) $((now - 84000)) $((now - 9000)) $((now - 4000)))
	T_LAST=($((now - 120)) $((now - 45)) $((now - 900)) $((now - 5400)) $((now - 1800)) $((now - 240)))
	T_MSG=(
		"upstream timed out (110: Connection timed out) while reading response header from upstream, client: 203.0.113.9, server: api.example.com, request: \"GET /v1/orders HTTP/1.1\", upstream: \"http://127.0.0.1:8080/v1/orders\""
		"requests with status 502 Bad Gateway"
		"Failed password for invalid user admin from 198.51.100.7 port 40022 ssh2"
		"systemd: Started Session 8821 of user dev."
		"slow request: GET /v1/search took 2.4s"
		"kernel: blk_update_request: I/O error, dev sdb, sector #"
	)
	T_EX1=(
		"2026/12/13 11:40:02 [error] 2191#2191: *8790 upstream timed out"
		"203.0.113.9 - - [13/Dec/2026:11:58:59 +0000] \"GET /v1/orders HTTP/1.1\" 502 157"
		"Dec 13 11:45:12 host sshd[4122]: Failed password for invalid user admin"
		"Dec 13 11:30:00 host systemd[1]: Started Session 8821 of user dev."
		"2026-12-13T11:30:12Z warn slow request: GET /v1/search took 2.4s"
		"2026-12-13 10:53:20 kernel: blk_update_request: I/O error, dev sdb, sector 8812"
	)
	T_EX2=(
		"2026/12/13 11:58:20 [error] 2191#2191: *8821 upstream timed out (110: Connection timed out) while reading response header from upstream, client: 203.0.113.9, server: api.example.com, request: \"GET /v1/orders HTTP/1.1\""
		"203.0.113.9 - - [13/Dec/2026:11:59:01 +0000] \"POST /v1/checkout HTTP/1.1\" 502 157 \"-\" \"Mozilla/5.0\""
		"Dec 13 11:58:44 host sshd[4180]: Failed password for invalid user admin from 198.51.100.7 port 40022 ssh2"
		"Dec 13 11:57:03 host systemd[1]: Started Session 8822 of user dev."
		"2026-12-13T11:59:30Z warn slow request: GET /v1/search took 3.1s"
		"2026-12-13 11:56:00 kernel: blk_update_request: I/O error, dev sdb, sector 99120"
	)

	# Saved searches: within, over, not yet run, a long name, a bad line.
	Q_NAME=(nginx-5xx auth-failures deploys
		"日本語 api deploy 2026-12-13 a very long saved search name that must clip" app-errors)
	Q_SRC=("file:/var/log/nginx/access.log;file:/var/log/nginx/error.log" file:/var/log/auth.log
		file:/home/dev/app/logs/api.log "file:/var/log/syslog" "file:/var/log/syslog")
	Q_MODE=(regex text-cs text text text)
	Q_WIN=(1h 24h 7d 30m 1h)
	Q_SEV=(warn any info notice loud)
	Q_THR=(50 20 0 100 10)
	Q_PAT=("\" [5][0-9][0-9] " "Failed password" deploy "deploy" error)
	Q_LAST=(12 63 "" 5 "")
	Q_BAD=("" "" "" "" "unknown severity \"loud\" in column 5")
	Q_LINE=("" "" "" "" "app errors|file:/var/log/syslog|text|1h|loud|10|error")

	Q_CH=(ops "" "" "" "") Q_QM=(60 "" "" "" "") Q_SCH=("*/15 * * * *" "" "" "" "")
	I_NAME=(db-outage-12-13 "2026-12-13 a very long incident name that has to clip" broken)
	I_FROM=("2026-12-13 03:10" "2026-12-12 23:00" "") I_TO=("2026-12-13 03:40" "2026-12-13 01:00" "")
	I_SRC=("file:/var/log/syslog;journal:;docker:db" file:/var/log/auth.log "")
	I_NOTE=("the disk of db was full; 日本語 note that is long enough to wrap over two lines of the pane" "" "")
	I_BAD=("" "" "line 4: bad name") I_LINE=("" "" "a b|x")

	# Two web logs: one busy with server errors, one quiet, one not read.
	AX_N[5]=184220 AX_UN[5]=12 AX_BY[5]=5368709120 AX_A[5]=$((now - 86000)) AX_B[5]=$((now - 20))
	AX_C[5]="0 160000 9000 4220 11000"
	AX_H[5]="200 100 90 80 120 300 900 4000 9000 12000 14000 15000 14000 13000 12000 11000 12000 13000 12000 9000 8000 7000 6000 5000"
	AX_HE[5]="0 0 0 0 0 2 4 10 30 60 90 100 80 70 60 4000 5000 900 200 90 60 40 30 20"
	AX_TOP[5]="P${US}90000${US}12${US}9000${US}/v1/orders"$'\n'"P${US}20000${US}0${US}0${US}/日本語/とても/長い/パス/that/must/clip/somewhere/here"$'\n'
	AX_TOP[5]+="F${US}9000${US}502${US}/v1/orders${US}"$'\n'"S${US}30012${US}900${US}44${US}/v1/export"$'\n'
	AX_TOP[5]+="I${US}50000${US}900${US}203.0.113.9${US}"$'\n'"E${US}20${US}900${US}2001:db8:1:2:3:4:5:6${US}"$'\n'"G${US}80000${US}Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36${US}${US}"$'\n'
	AX_N[7]=0 AX_UN[7]=0 AX_BY[7]=0 AX_C[7]="0 0 0 0 0" AX_H[7]="0 0" AX_HE[7]="0 0" AX_TOP[7]=""

	V_NAME=(rsyslog promtail vector filebeat)
	V_ST=(running running stopped running)
	V_CONF=(/etc/rsyslog.conf /etc/promtail/config.yml /etc/vector/vector.yaml /etc/filebeat/filebeat.yml)
	V_TGT=("logs.example.com:514 tcp${PS}10.0.0.9:514 udp" "https://loki.example.com/loki/api/v1/push" "https://es.example.com:9200" "")
	V_ERR=("" "level=error msg=\"final error sending batch\" status=429 host=loki.example.com" "" "")
	J_FWD=yes

	# The SPACE sheet order (largest first; see scan_job's awk).
	SP_ORD=(5 11 13 16 6 2 0 7 9 1 15 8 4 3 10 14 17)
	return 0
}

# macOS: files plus the unified log, so the OSLOG detail branch and the
# missing JOURNAL/DOCKER/EVENT groups are drawn too.
fr_logs_macos() {
	local now=$FR_LNOW
	fr_logs_reset
	BK=macos

	src_add file /var/log/system.log system.log
	fr_logs_file 0 /var/log/system.log system.log "" "" "" \
		2202009 $((now - 240)) "Dec 13 11:56" 2 1048576
	S_E1[0]=0 S_W1[0]=1 S_E24[0]=3 S_W24[0]=20

	src_add oslog "" "unified log"
	S_E1[1]=0 S_W1[1]=0 S_E24[1]=7 S_W24[1]=30
	SP_ORD=(0)
	return 0
}

frames_states() {
	printf '%s\n' sources errors space searches search noresults help settings \
		pending empty toast busy errsbusy marked compact smallfull tiny \
		access shipping incident spike hardware
	((FR_QUICK)) && return 0
	printf '%s\n' msg serr badsearch notrun root journal journalall docker \
		nolimits exited rotated denied big norule longname cjk unified \
		emptyerr emptysearch end kernel accesszero accessbusy emptyaccess emptyship shipstop shipnone badincident newsearch
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. sources carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' sources help
}

fr_logs_pick() { # f_idx value : select the row holding it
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
	fr_logs_linux

	case $st in
	sources) SHEET=0 ;;
	errors) SHEET=1 ;;
	space) SHEET=2 ;;
	searches) SHEET=3 ;;
	access | accesszero) SHEET=4 ;;
	accessbusy)
		SHEET=4
		AX_N=() AC_STATE=pending
		BG_PID=$$
		JOB=access
		BUSY_MSG="reading access logs…"
		;;
	emptyaccess)
		SHEET=4
		fr_logs_reset
		;;
	emptyship)
		SHEET=5
		fr_logs_reset
		;;
	shipping | shipstop | shipnone) SHEET=5 ;;
	incident | badincident) SHEET=3 ;;
	newsearch)
		SHEET=3
		Q_WIN[2]=new
		;;
	hardware) SHEET=1 ;;
	spike | kernel) SHEET=0 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="error"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-source"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_logs_reset
		LOADED=0
		ERR_STATE=""
		;;
	empty)
		fr_logs_reset
		;;
	emptyerr)
		SHEET=1
		fr_logs_reset
		;;
	emptysearch)
		SHEET=3
		fr_logs_reset
		;;
	toast)
		TOAST="✔ emptied /var/log/syslog"
		TOASTC=$GR
		;;
	busy)
		fr_logs_reset
		LOADED=0
		ERR_STATE=""
		BG_PID=$$
		JOB=scan
		BUSY_MSG="finding log sources…"
		;;
	errsbusy)
		SHEET=0
		ERR_STATE=pending
		BG_PID=$$
		JOB=errs
		BUSY_MSG="counting errors…"
		;;
	marked)
		SHEET=0
		MARKS=" file:/var/log/syslog file:/var/log/nginx/access.log "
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
	root)
		SHEET=0
		SUDO_SCAN=1
		LG_ELEV=n
		;;
	msg)
		SHEET=1
		;;
	serr)
		SHEET=1
		;;
	badsearch)
		SHEET=3
		;;
	notrun)
		SHEET=3
		;;
	journal)
		SHEET=0
		;;
	docker)
		SHEET=0
		;;
	rotated)
		SHEET=0
		;;
	denied)
		SHEET=0
		;;
	big) SHEET=2 ;;
	nolimits) SHEET=2 ;;
	norule) SHEET=0 ;;
	longname) SHEET=0 ;;
	cjk) SHEET=0 ;;
	unified)
		SHEET=0
		fr_logs_macos
		;;
	end) SHEET=0 ;;
	esac

	src_groups
	build_list

	case $st in
	msg) fr_logs_pick 100000 ;;
	hardware) fr_logs_pick 100005 ;;
	incident) fr_logs_pick 100000 ;;
	badincident) fr_logs_pick 100002 ;;
	newsearch) fr_logs_pick 2 ;;
	spike) fr_logs_pick 0 ;;
	kernel) fr_logs_pick 18 ;;
	access) fr_logs_pick 5 ;;
	accesszero) fr_logs_pick 7 ;;
	shipping) fr_logs_pick 1 ;;
	shipstop) fr_logs_pick 2 ;;
	shipnone) fr_logs_pick 3 ;;
	serr) fr_logs_pick 6 ;;
	badsearch) fr_logs_pick 4 ;;
	notrun) fr_logs_pick 2 ;;
	journal) fr_logs_pick 12 ;;
	journalall) fr_logs_pick 11 ;;
	docker) fr_logs_pick 13 ;;
	nolimits) fr_logs_pick 13 ;;
	exited) fr_logs_pick 15 ;;
	rotated) fr_logs_pick 9 ;;
	denied) fr_logs_pick 17 ;;
	longname) fr_logs_pick 7 ;;
	cjk) fr_logs_pick 8 ;;
	unified) fr_logs_pick 1 ;;
	big) fr_logs_pick 5 ;;
	norule) fr_logs_pick 10 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
