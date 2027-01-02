# frames.sh — the ports tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the socket
# set is fed through scan_apply exactly as scan_job output would be
# (B/L/N/O/D/K lines — listener merging, connection aggregation and the
# docker port map are the real code), the watch list and probe results are
# set directly, and nothing here runs ss, netstat, lsof or a probe.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="PORTS MANAGER"
	TUI_DWG="PRT-007"
	SUDO=""
	return 0
}

fr_ports_reset() {
	P_PROTO=() P_FAM=() P_PORT=() P_ADDRS=() P_PID=() P_NAME=() P_USER=() P_SVC=()
	P_SC=() P_CL=() P_ORD=()
	C_PROTO=() C_PID=() C_NAME=() C_USER=() C_RA=() C_RPS=() C_LPS=() C_N=()
	C_EST=() C_CW=() C_OTH=() C_ST=() C_ORD=()
	O_PID=() O_USER=() O_ET=() O_UNIT=() O_CMD=()
	K_PROTO=() K_PORT=() K_NAME=() K_CPORT=()
	BL_PROTO=() BL_PORT=() BL_SC=() BL_NM=() BL_ADDR=()
	DF_K=() DF_BL=() DF_GC=() P_DF=()
	RM_RA=() RM_N=() RM_L=() RM_ORD=()
	BASE_ON=0 BASE_AT=0 BASE_ROOT=0 BASE_LOST="" DYN=32768
	BYR=0 BW=0 BW_ON=0
	EPOCH0=1000000
	HAVE_DOCKER=0
	W_TGT=() W_LBL=() W_HOST=() W_PORT=() W_LOC=()
	R_TGT=() R_RES=() R_MS=() R_AT=() R_SINCE=() R_HIST=() R_EV=()
	BK=pending BK_NOTE=""
	ADMIN=0
	SUDO_SCAN=0
	HIDE_LO=0
	AUTO=0
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	return 0
}

# One ss host: a loopback api with clients, sshd on v4+v6, an exposed
# postgres, a loopback redis, the docker daemon's unauthenticated 2375, a
# name-server on udp/53, a LAN grafana, an ownerless 9090 (another user's,
# seen without sudo), a local ollama, a docker-published 8081 and a
# long-named process. Connections: established, close-wait, SYN_SENT and
# FIN_WAIT aggregates.
fr_ports_linux() {
	fr_ports_reset
	BASE_ON=${FR_BASE:-0} BASE_AT=$((EPOCH0 + SECONDS - 500000))
	if ((BASE_ON)); then
		BL_PROTO=(tcp tcp tcp udp tcp tcp) BL_PORT=(22 5432 2375 53 3000 7000)
		BL_SC=(any loopback loopback any lan any) BL_NM=(sshd postgres dockerd named grafana-server old-server)
		BL_ADDR=("0.0.0.0 ::" 127.0.0.1 127.0.0.1 0.0.0.0 192.168.1.20 "0.0.0.0 :: 192.168.100.200")
	fi
	scan_apply <<'EOF'
B|ss|0|full|0|
L|tcp|4|127.0.0.1|8080|1234|node|dev|http-alt
L|tcp|4|0.0.0.0|22|900|sshd|root|ssh
L|tcp|6|::|22|900|sshd|root|ssh
L|tcp|4|0.0.0.0|5432|2345|postgres|postgres|postgresql
L|tcp|4|127.0.0.1|6379|3456|redis-server|dev|redis
L|tcp|4|0.0.0.0|2375|4567|dockerd|root|docker
L|udp|4|0.0.0.0|53|567|dnsmasq|dns|domain
L|tcp|4|192.168.1.20|3000|6789|grafana-server|dev|grafana
L|tcp|4|0.0.0.0|9090||||
L|tcp|4|127.0.0.1|11434|7890|ollama|dev|
L|tcp|4|0.0.0.0|8081|8888|docker-proxy|root|
L|tcp|4|127.0.0.1|4321|9999|very-long-process-name-that-clips|dev|
L|tcp|4|127.0.0.1|9229|1234|node|dev|
N|tcp|4|127.0.0.1|8080|10.0.0.14|51234|ESTABLISHED|1234|node|dev
N|tcp|4|127.0.0.1|8080|10.0.0.14|51235|ESTABLISHED|1234|node|dev
N|tcp|4|127.0.0.1|8080|10.0.0.14|51236|ESTABLISHED|1234|node|dev
N|tcp|4|127.0.0.1|8080|203.0.113.9|443|ESTABLISHED|1234|node|dev
N|tcp|4|127.0.0.1|6379|127.0.0.1|55001|ESTABLISHED|3456|redis-server|dev
N|tcp|4|10.0.0.5|5432|10.0.0.9|40001|CLOSE_WAIT|2345|postgres|postgres
N|tcp|4|10.0.0.5|5432|10.0.0.9|40002|CLOSE_WAIT|2345|postgres|postgres
N|tcp|4|127.0.0.1|4321|198.51.100.7|25|SYN_SENT|9999|very-long-process-name-that-clips|dev
N|tcp|4|127.0.0.1|8080|127.0.0.1|60001|FIN_WAIT|1234|node|dev
O|1234|dev|2-03:14:22|api.service|node /srv/api/server.js --port 8080
O|900|root|31-02:00:00|sshd.service|/usr/sbin/sshd -D
O|2345|postgres|7-00:00:00|postgresql.service|postgres: writer process
O|8888|root|1-00:00:00||/usr/bin/docker-proxy -proto tcp -host-ip 0.0.0.0 -host-port 8081 -container-port 80
D|
K|tcp|8081|web|80
T|on
T|L|8080||4100|5900000
T|C|1234|10.0.0.14|4100|5900000
T|C|1234|203.0.113.9|120|0
EOF

	W_TGT=(8080 "db.internal:5432" 9999 "8.8.8.8:53")
	W_LBL=(api "primary db" "free slot?" public-dns)
	W_HOST=("" db.internal "" 8.8.8.8)
	W_PORT=(8080 5432 9999 53)
	W_LOC=(1 0 1 0)
	R_TGT=("db.internal:5432" "8.8.8.8:53")
	R_RES=(open timeout)
	R_MS=(12 3000)
	at_now
	R_AT=($((NOW - 5)) $((NOW - 3600)))
	R_SINCE=($((NOW - 90000)) $((NOW - 3600)))
	R_HIST=(uuuuuuuuudduuuuuuuuuuuuduuuuuuuuuuuuu uuud)
	R_EV=("$((NOW - 180000)):d $((NOW - 179000)):u $((NOW - 90700)):d $((NOW - 90000)):u" "$((NOW - 3600)):d")
	return 0
}

frames_states() {
	printf '%s\n' listening connections check search noresults help settings \
		pending empty toast busy compact smallfull tiny missing badge \
		baseline nobase flagged remotes traffic
	((FR_QUICK)) && return 0
	printf '%s\n' lisdb lisdocker lisnopid lislong lisssh connclose connsyn \
		watchremote watchfree watchdns hidelo sudo noconn end \
		basenew basewide basegone baselost basesame remotemany trafficconn
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. listening carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' listening help
}

fr_ports_pick() { # f_idx value : select the row holding it
	local k
	for ((k = 0; k < COUNT; k++)); do
		[[ ${F_IDX[$k]} == "$1" ]] && {
			SEL=$k
			return 0
		}
	done
	return 1
}

fr_ports_row() { # kind : the first baseline row of that kind
	local k
	for ((k = 0; k < ${#DF_K[@]}; k++)); do
		[[ ${DF_K[$k]} == "$1" ]] && fr_ports_pick "$k" && return
	done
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
	FR_BASE=0
	case $st in base* | flagged) FR_BASE=1 ;; esac
	fr_ports_linux

	if [[ $st == baselost ]]; then
		BK=lsof BASE_ROOT=1
		base_eval
	fi
	case $st in
	listening | lisdb | lisdocker | lisnopid | lislong | lisssh | hidelo | sudo) SHEET=0 ;;
	connections | connclose | connsyn | noconn) SHEET=1 ;;
	base* | nobase) SHEET=3 ;;
	flagged) SHEET=0 ;;
	remotes | remotemany) SHEET=1 BYR=1 ;;
	traffic) SHEET=0 BW=1 ;;
	trafficconn) SHEET=1 BW=1 BYR=1 ;;
	check | watchremote | watchfree | watchdns) SHEET=2 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="postgres"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-port"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_ports_reset
		BK=pending
		LOADED=0
		;;
	missing)
		fr_ports_reset
		BK=none
		BK_NOTE="no ss, netstat or lsof found"
		;;
	empty)
		P_PROTO=() P_FAM=() P_PORT=() P_ADDRS=() P_PID=() P_NAME=() P_USER=() P_SVC=()
		P_SC=() P_CL=() P_ORD=()
		C_PROTO=() C_PID=() C_NAME=() C_USER=() C_RA=() C_RPS=() C_LPS=() C_N=()
		C_EST=() C_CW=() C_OTH=() C_ST=() C_ORD=()
		O_PID=() O_USER=() O_ET=() O_UNIT=() O_CMD=()
		K_PROTO=() K_PORT=() K_NAME=() K_CPORT=()
		W_TGT=() W_LBL=() W_HOST=() W_PORT=() W_LOC=()
		R_TGT=() R_RES=() R_MS=() R_AT=()
		;;
	toast)
		TOAST="✔ killed pid 4567 (dockerd)"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="reading sockets…"
		;;
	compact) DENSITY=compact ;;
	badge) UPD_BADGE="v1.9.9" ;; # header update badge (shared sheet header)
	smallfull)
		DENSITY=comfortable
		FR_COLS=50
		FR_ROWS=10
		;;
	tiny)
		FR_COLS=32
		FR_ROWS=6
		;;
	hidelo) HIDE_LO=1 ;;
	sudo)
		SUDO_SCAN=1
		ADMIN=1
		;;
	noconn)
		C_PROTO=() C_PID=() C_NAME=() C_USER=() C_RA=() C_RPS=() C_LPS=() C_N=()
		C_EST=() C_CW=() C_OTH=() C_ST=() C_ORD=()
		;;
	end) SHEET=2 ;;
	esac
	[[ $st == empty ]] && RM_RA=() RM_N=() RM_L=() RM_ORD=()

	build_list

	case $st in
	traffic) fr_ports_pick 0 ;;
	flagged) fr_ports_pick 4 ;;
	basewide) fr_ports_row wider ;;
	basegone) fr_ports_row gone ;;
	basesame) fr_ports_row same ;;
	remotemany) fr_ports_pick 2 ;;
	lisdb) fr_ports_pick 2 ;;
	lisdocker) fr_ports_pick 9 ;;
	lisnopid) fr_ports_pick 7 ;;
	lislong) fr_ports_pick 10 ;;
	lisssh) fr_ports_pick 1 ;;
	connclose) fr_ports_pick 3 ;;
	connsyn) fr_ports_pick 4 ;;
	watchremote) fr_ports_pick 1 ;;
	watchfree) fr_ports_pick 2 ;;
	watchdns) fr_ports_pick 3 ;;
	sudo) fr_ports_pick 7 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
