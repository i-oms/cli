# frames.sh — the net tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the Linux
# interface set is fed through scan_apply, check results through
# check_apply, lookups through dns_apply and hops through
# trace_apply_line, exactly as the jobs emit them; the watch list itself
# is set directly. Nothing here runs ip, dig, curl, ping or traceroute.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="NETWORK TOOLKIT"
	TUI_DWG="NET-013"
	SUDO=""
	return 0
}

fr_net_reset() {
	nk_epoch
	BK=pending NOS="" BKL="" HOSTN="" DOMAIN=""
	GW4="" GW4IF="" GW6="" DNS_SRV="" DNS_VIA="" PROXY="" SCAN_NOTE=""
	PUB4="" PUB6="" PUB_ERR="" PUB_AT=0
	AUTO=0 PUBLIC=0
	WATCH_BAD=0
	NLIVE=0 EVERY=0 NCHAN="" SCHED_ST="" PM_HOST="" PM_TXT=""
	I_PAR=() I_LINK=() I_MST=() I_TREE=() NB_VEN=()
	RA_KEY=() RA_RX=() RA_TX=() RA_IN=() RA_OUT=() RA_HI=() RA_HO=()
	WK_NAME=() WK_MAC=() WK_BC=() WK_VEN=()
	FL_LABEL="systemd-resolved" NI_RUN=/run/cli-toolbox-net
	I_NAME=() I_STATE=() I_KIND=() I_V4=() I_V6=() I_MAC=() I_MTU=() I_GW=()
	I_DNS=() I_DHCP=() I_DESC=() I_LEASE=() I_RX=() I_TX=() I_ORD=()
	RT_DST=() RT_GW=() RT_IF=() RT_MET=() RT_FAM=()
	NB_IP=() NB_MAC=() NB_IF=() NB_ST=()
	WIFI_IF="" WIFI_SSID="" WIFI_SIG="" WIFI_RATE="" WIFI_BAND="" WIFI_RADIO="" WIFI_CH=""
	W_KEY=() W_KIND=() W_TGT=() W_LBL=() W_OPT=()
	R_KEY=() R_RES=() R_MS=() R_MSG=() R_AT=() R_INFO=() R_HIST=()
	Q_NAME=() Q_TYPE=() Q_SRV=() Q_USED=() Q_ST=() Q_ANS=() Q_TTL=() Q_MS=()
	Q_AT=() Q_TOOL=() Q_SYS=() Q_CMP=() Q_ERR=()
	H_N=() H_IP=() H_MS=() H_SENT=() H_RECV=() H_AVG=() H_HIST=()
	TR_ST="" TR_MSG="" TR_TOOL="" TR_TGT=""
	LASTQ=-1
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	return 0
}

fr_net_linux() {
	fr_net_reset
	scan_apply <<'EOF'
B|linux|ip addr|dev-laptop|home|192.168.1.1|eth0||1.1.1.1 8.8.8.8|/etc/resolv.conf||
I|lo|up|lo|127.0.0.1/8|::1/128|00:00:00:00:00:00|65536||||||0|0
I|eth0|up|eth|192.168.1.42/24|fe80::aabb:ccff:fedd:ee02/64|aa:bb:cc:dd:ee:02|1500|||yes|Intel Wi-Fi 6 AX200||1847623|924110
I|docker0|down|virt|172.17.0.1/16||02:42:ac:11:00:01|1500||||||0|0
I|veth0|up|virt||||1500||||||0|0
I|tun0|up|vpn|10.8.0.2/32|||1400||||||120440|99310
I|wlan1|down|eth||||1500||||||0|0
T|0.0.0.0/0|192.168.1.1|eth0|600|4
T|192.168.1.0/24||eth0|0|4
T|::/0|fe80::1|eth0|1024|6
A|192.168.1.1|aa:bb:cc:dd:ee:01|eth0|REACHABLE
A|192.168.1.99|aa:bb:cc:dd:ee:63|eth0|STALE
R|eth0|1.1.1.1 8.8.8.8
W|eth0|HomeNet|82|866.7 Mbps|5 GHz|Wi-Fi 6|36
U|203.0.113.44|||0
V|aa:bb:cc|Example Networks GmbH
L|docker0||bridge · STP off|
L|veth0|docker0|veth pair|forwarding
L|tun0||tun device|
EOF

	W_KEY=("http:https://api.example.com/health" "tcp:db.internal:5432"
		"ping:8.8.8.8" "dns:example.com:A" "http:https://old.example.com/status")
	W_KIND=(http tcp ping dns http)
	W_TGT=("https://api.example.com/health" "db.internal:5432" "8.8.8.8"
		"example.com:A" "https://old.example.com/status")
	W_LBL=("api health" "primary db" "" "" "old status page")
	W_OPT=("" "" "" "" "paused=1")
	check_apply <<'EOF'
K|http:https://api.example.com/health|ok|210|200 OK in 210 ms|200^https://api.example.com/health^1^https://api.example.com/health^12^30^45^120^210^512^93.184.216.34^87^1^200|1797163200
K|tcp:db.internal:5432|warn|1800|open (slow: 1800 ms)||1797163100
K|ping:8.8.8.8|fail||no reply||1797160000
EOF
	check_apply <<'EOF'
K|http:https://api.example.com/health|ok|180|200 OK in 180 ms|200^https://api.example.com/health^0^^9^22^38^98^180^512^93.184.216.34^87^1^200|1797163300
K|ping:8.8.8.8|fail||no reply||1797160600
EOF

	dns_apply <<'EOF'
Q|example.com|A|system|cloudflare|ok|A 93.184.216.34|300|12|1797163200|dig||1.1.1.1#ok#A 93.184.216.34#15~8.8.8.8#ok#A 93.184.216.34#22~9.9.9.9#timeout##5000|
Q|example.com|MX|1.1.1.1|1.1.1.1|ok|MX 0 mail.example.com^MX 10 mail2.example.com|300|45|1797163100|dig|MX 0 other.example.com||
Q|no-such-host-xyz.example|A|8.8.8.8|8.8.8.8|nx||0|30|1797163000|dig|||NXDOMAIN
Q|very-long-subdomain-name-that-must-clip-in-the-row.example.com|AAAA|system|system|nodata||0|9|1797162900|dig|||
EOF

	TR_TGT=example.com
	trace_apply_line "S|traceroute"
	trace_apply_line "P|1|192.168.1.1|2"
	trace_apply_line "P|2|10.0.0.1|9"
	trace_apply_line "P|3|*|-1"
	trace_apply_line "P|4|203.0.113.1|26"
	trace_apply_line "F|done|"
	H_SENT[1]=5 H_RECV[1]=4 H_AVG[1]=11 H_HIST[1]="8 11 9 12 10"
	H_SENT[3]=5 H_RECV[3]=0 H_AVG[3]="" H_HIST[3]="-1 -1 -1"
	return 0
}

frames_states() {
	printf '%s\n' ifaces dns checks path info lan search noresults help settings \
		pending empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' iflo ifdown ifvirt dnsovr dnscmp dnsnx chkhttp chkwarn \
		chkdown chknew chkpause hopstar hoploss hopok infopub infowifi end \
		live bond ifkeep lansaved lannone chkmute chkmask infosched pathmtu
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. ifaces carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' ifaces help bond
}

fr_net_pick() { # f_idx value : select the row holding it
	local k
	for ((k = 0; k < COUNT; k++)); do
		[[ ${F_IDX[$k]} == "$1" ]] && {
			SEL=$k
			return 0
		}
	done
	return 1
}

fr_net_bond() { # a bond with a dead member under a bridge, a VLAN on top, and a loop that must not hang
	scan_apply <<'EOF'
B|linux|ip addr|server|home|192.168.1.1|vlan10||1.1.1.1|/etc/resolv.conf||
I|eth0|up|eth|||aa:bb:cc:dd:ee:02|1500||||||5|5
I|eth1|down|eth|||aa:bb:cc:dd:ee:03|1500||||||5|5
I|bond0|up|eth|||aa:bb:cc:dd:ee:02|1500||||||10|10
I|bond0.10|up|eth|192.168.1.5/24||aa:bb:cc:dd:ee:02|1500|192.168.1.1|||||10|10
I|br0|up|eth|||aa:bb:cc:dd:ee:02|1500||||||10|10
I|a0|up|eth||||1500||||||0|0
I|b0|up|eth||||1500||||||0|0
L|eth0|bond0||active
L|eth1|bond0||member down
L|bond0|br0|bond · active-backup · active eth0 · 1 of 2 members up|degraded
L|bond0.10|bond0|VLAN 10|
L|br0||bridge · STP on|
L|a0|b0|macvlan bridge|
L|b0|a0|macvlan bridge|
EOF
}

frames_apply() { # STATE
	local st=$1 k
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
	fr_net_linux

	case $st in
	ifaces | iflo | ifdown | ifvirt) SHEET=0 ;;
	dns | dnsovr | dnscmp | dnsnx) SHEET=1 ;;
	checks | chkhttp | chkwarn | chkdown | chknew | chkpause) SHEET=2 ;;
	path | hopstar | hoploss | hopok) SHEET=3 ;;
	info | infopub | infowifi) SHEET=4 ;;
	infosched) SHEET=4 SCHED_ST=on EVERY=5 NCHAN=a-rather-long-channel-name ;;
	chkmute) SHEET=2 W_OPT[2]="mute=2999-12-31 23:59" ;;
	chkmask)
		SHEET=2
		W_TGT[0]="https://monitor:fixture-password@api.example.com/health?token=fixture-token&verbose" W_LBL[0]=""
		W_OPT[0]="header=Authorization: Bearer fixture-token"
		;;
	pathmtu) SHEET=3 PM_HOST=$TR_TGT PM_TXT="1412 bytes · TCP data 1372" ;;
	bond) fr_net_bond ;;
	ifkeep) # a changed interface waits for its "keep"
		bg_dir && NI_RUN=$BG_DIR && : >"$BG_DIR/meta"
		;;
	live)
		NLIVE=1
		rate_put 0 eth0 1000 1000 0
		for k in 200000 999999999 5000 0 70000000; do
			rate_put 0 eth0 $((RA_RX[0] + k)) $((RA_TX[0] + k / 7)) 2000
		done
		;;
	lan | lansaved | lannone)
		SHEET=5
		WK_NAME=(nas "a device name of exactly forty characters") WK_MAC=(aa:bb:cc:dd:ee:63 00:11:22:33:44:55)
		WK_BC=(192.168.1.255 255.255.255.255) WK_VEN=("Example Networks GmbH" "")
		[[ $st == lannone ]] && WK_NAME=() WK_MAC=() WK_BC=() NB_IP=() NB_MAC=() NB_IF=() NB_ST=()
		;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="eth0"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-iface"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_net_reset
		BK=pending
		LOADED=0
		;;
	empty)
		I_NAME=() I_STATE=() I_KIND=() I_V4=() I_V6=() I_MAC=() I_MTU=() I_GW=()
		I_DNS=() I_DHCP=() I_DESC=() I_LEASE=() I_RX=() I_TX=() I_ORD=()
		RT_DST=() RT_GW=() RT_IF=() RT_MET=() RT_FAM=()
		NB_IP=() NB_MAC=() NB_IF=() NB_ST=()
		I_PAR=() I_LINK=() I_MST=() I_TREE=()
		Q_NAME=() Q_TYPE=() Q_SRV=() Q_USED=() Q_ST=() Q_ANS=() Q_TTL=() Q_MS=()
		Q_AT=() Q_TOOL=() Q_SYS=() Q_CMP=() Q_ERR=()
		W_KEY=() W_KIND=() W_TGT=() W_LBL=() W_OPT=()
		R_KEY=() R_RES=() R_MS=() R_MSG=() R_AT=() R_INFO=() R_HIST=()
		H_N=() H_IP=() H_MS=() H_SENT=() H_RECV=() H_AVG=() H_HIST=()
		BK=ok
		;;
	toast)
		TOAST="✔ api health is up"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="reading interfaces…"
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
	end) SHEET=4 ;;
	esac

	build_list

	case $st in
	iflo) fr_net_pick 0 ;;
	ifdown) fr_net_pick 2 ;;
	ifvirt) fr_net_pick 3 ;;
	dnsovr) fr_net_pick 1 ;;
	dnscmp) fr_net_pick 0 ;;
	dnsnx) fr_net_pick 2 ;;
	chkhttp | chkmask) fr_net_pick 0 ;;
	chkwarn) fr_net_pick 1 ;;
	chkdown) fr_net_pick 2 ;;
	chknew) fr_net_pick 3 ;;
	chkpause) fr_net_pick 4 ;;
	hopstar) fr_net_pick 2 ;;
	hoploss) fr_net_pick 1 ;;
	hopok) fr_net_pick 3 ;;
	infopub) fr_net_pick 3 ;;
	infowifi) fr_net_pick 4 ;;
	infosched) fr_net_pick 10 ;;
	chkmute) fr_net_pick 2 ;;
	bond) fr_net_pick 2 ;;
	ifkeep) fr_net_pick 1 ;;
	lansaved) fr_net_pick "$((IX_SAVED + 1))" ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
