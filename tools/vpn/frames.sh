# frames.sh — the vpn tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: nothing here
# may run wg, wg-quick, tailscale or any other command, and nothing may write
# outside the harness scratch folder. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="VPN MANAGER"
	TUI_DWG="VPN-024"
	return 0
}

fr_vpn_clear() {
	T_BK=() T_NAME=() T_IF=() T_UP=() T_ADDR=() T_PORT=() T_PUB=() T_NPEER=()
	T_RX=() T_TX=() T_HS=() T_CONF=() T_AUTO=() T_NOTE=()
	P_OFF=() P_CFG=() P_EXP=() P_SINCE=() P_FIRST=() P_WEEK=() P_DAYS=() P_ROUTE=()
	P_BK=() P_TUN=() P_NAME=() P_PUB=() P_EP=() P_ALLOW=() P_HS=() P_RX=() P_TX=()
	P_KA=() P_ON=() P_OS=() P_DNS=() P_EXIT=() P_RELAY=() P_CUR=() P_LAST=() P_LIVE=()
	C_NAME=() C_PATH=() C_MODE=() C_UID=() C_ADDR=() C_PORT=() C_NPEER=() C_DNS=()
	C_PRIV=() C_PUB=() C_AUTO=() C_TI=() C_SAVE=() C_SINCE=()
	N_CONF=() N_PUB=() N_NAME=() N_ALLOW=() N_EP=() N_KA=() N_OFF=() N_EXP=() N_SINCE=()
	W_HP=() W_PUB=() W_PATH=() W_TO=()
	Y_KEY=() Y_VAL=() Y_SC=() Y_NOTE=() Y_JT=()
}

# The fixture data set: a WireGuard server (up, three peers), a down config
# with a loose mode, a long-named tunnel, and a tailnet with an exit node.
fr_vpn_fixture() {
	fr_vpn_clear
	LOADED=1
	JOB=""
	VP_OS=linux
	WG=/usr/bin/wg WGQ=/usr/bin/wg-quick TS=/usr/bin/tailscale WGEXE=""
	VP_DIR=/etc/wireguard
	VP_VIA=root WG_ST=ok WG_ERR="" CONF_ST=ok TS_ST=ok TS_ERR=""
	NOW=1797501600 TODAY=2026-12-17 TODAYC=20804 EX_JOB=on EX_LOG="2026-12-16 09:07 wg0: guest has expired and is switched off" CRL_LEFT=""
	TS_KEYX="" TS_SSH=false TS_ADV="" TS_APP=""
	TS_STATE=Running TS_NET=dev@example.com TS_HOST=build-box
	TS_IPS="100.101.1.5 fd7a:115c:a1e0::5" TS_DNS=build-box.tail1234.ts.net. TS_VER=1.90.1
	TS_HEALTH="Some peers are advertising routes but --accept-routes is false" TS_AUTH=""
	NT_SSH=0 NT_SSH_IN=0 SSH_DEV="" NT_SSH_FROM="" NT_SSH_LADDR="" NT_SSH_PORT=""

	T_BK=(wg wg wg ts)
	T_NAME=(wg0 lab frame-fixture-a-very-long-tunnel-name-that-must-clip dev@example.com)
	T_IF=(wg0 lab wgx tailscale)
	T_UP=(1 0 1 1)
	T_ADDR=("10.8.0.1/24" "10.9.0.1/24" "10.77.0.1/24 fd00:77::1/64" "100.101.1.5 fd7a:115c:a1e0::5")
	T_PORT=(51820 51821 "" "")
	T_PUB=(iA1XJpLOuimuCL5Gk6cBOKHgCKnBENSPGH9fUcXUhFM= Qk2mYV8f0d8Hn4q1y0e8z1xQyCMcY0Gk2W8a9rS3t2k= "" "")
	T_NPEER=(3 1 0 3)
	T_RX=(73400320 0 0 52428800)
	T_TX=(10485760 0 0 1048576)
	T_HS=(1797501590 0 0 0)
	T_CONF=(0 1 -1 -1)
	T_AUTO=(enabled disabled "" "")

	P_BK=(wg wg wg wg ts ts ts)
	P_TUN=(0 0 0 1 3 3 3)
	P_NAME=(laptop "phone 2" "" tablet laptop-mac exit-ams old-pi)
	P_PUB=(Ys929EcG9F6lbl8EsO/2HSgK4U2aNMLAjzsh/YxxPQo= NZHhmUybyBF8ZdJr/Zm7ehk7iFbhw5galEmuV5Uvjxg= 6Xv0eK3eW9kP0m0b9gq4x8m0ZtqfY1o4m8m3o4mD5Gk= Pq7cB4gS9xYV0e2mTt6bJm3kQ1nW5zL8rD0aF4hC2eU= "" "" "")
	P_EP=(172.19.0.3:57277 198.51.100.7:51820 "" "" 203.0.113.4:41641 "" "")
	P_ALLOW=("10.8.0.2/32" "10.8.0.3/32,fd00:8::3/128,192.168.50.0/24" "10.8.0.9/32" "10.9.0.2/32" "100.101.1.7,fd7a:115c:a1e0::7" "100.101.1.9" "100.101.1.11")
	P_HS=(1797501590 1797500600 0 "" "" "" "")
	P_RX=(52428800 1048576 0 0 52428800 0 0)
	P_TX=(1048576 4096 0 0 1048576 0 0)
	P_KA=(25 "" "" 25 "" "" "")
	P_ON=(-1 -1 -1 -1 1 1 0)
	P_LIVE=(1 1 1 0 1 1 1)
	P_OS=("" "" "" "" macOS linux linux)
	P_DNS=("" "" "" "" laptop-mac.tail1234.ts.net exit-ams.tail1234.ts.net old-pi.tail1234.ts.net)
	P_EXIT=(0 0 0 0 0 1 2)
	P_RELAY=("" "" "" "" fra ams "")
	P_CUR=("" "" "" "" "" "" "")
	P_LAST=("" "" "" "" "" "" "2026-12-15T08:30:00Z")

	T_NOTE=("" "" "" "")
	P_OFF=(0 0 0 0 0 0 0)
	P_CFG=(0 1 -1 2 -1 -1 -1)
	P_EXP=("" 2026-12-20 "" "" 2027-03-01 "" "")
	P_SINCE=(2026-11-07 "" "" "" "" "" "")
	P_FIRST=(1796000000 1796000000 "" "" 1796000000 "" "")
	P_WEEK=(734003200 0 "" "" 52428800 "" "")
	P_DAYS=("- - - 0 1048576 52428800 9437184 0 0 104857600 314572800 209715200 52428800 73400320" "" "" "" "- - - - - - - - - - - 0 1048576 52428800" "" "")
	P_ROUTE=("" "" "" "" "192.168.7.0/24" "" "")

	C_NAME=(wg0 lab)
	C_SAVE=(0 1)
	C_SINCE=(2026-10-01 "")
	C_PATH=(/etc/wireguard/wg0.conf /etc/wireguard/lab.conf)
	C_MODE=(-rw------- -rw-r--r--)
	C_UID=(0 0)
	C_ADDR=("10.8.0.1/24" "10.9.0.1/24")
	C_PORT=(51820 51821)
	C_NPEER=(2 1)
	C_DNS=("" "1.1.1.1")
	C_PRIV=(1 1)
	C_PUB=(iA1XJpLOuimuCL5Gk6cBOKHgCKnBENSPGH9fUcXUhFM= Qk2mYV8f0d8Hn4q1y0e8z1xQyCMcY0Gk2W8a9rS3t2k=)
	C_AUTO=(enabled disabled)
	C_TI=(0 1)
	N_CONF=(wg0 wg0 lab)
	N_PUB=(Ys929EcG9F6lbl8EsO/2HSgK4U2aNMLAjzsh/YxxPQo= NZHhmUybyBF8ZdJr/Zm7ehk7iFbhw5galEmuV5Uvjxg= Pq7cB4gS9xYV0e2mTt6bJm3kQ1nW5zL8rD0aF4hC2eU=)
	N_NAME=(laptop "phone 2" tablet)
	N_ALLOW=("10.8.0.2/32" "10.8.0.3/32,fd00:8::3/128,192.168.50.0/24" "10.9.0.2/32")
	N_EP=("" "" "")
	N_KA=("" "" 25)
	N_OFF=(0 0 0)
	N_EXP=("" 2026-12-20 "")
	N_SINCE=(2026-11-07 "" "")

	Y_KEY=(wireguard-tools wg-quick "kernel module" "forwarding IPv4" "forwarding IPv6" access "config folder" tailscale "tailscale health" "port wg0" "port lab")
	Y_VAL=(v1.0.20210914 /usr/bin/wg-quick loaded on off root /etc/wireguard Running warnings 51820/udp 51821/udp)
	Y_SC=(g g g g d g g g y d d)
	Y_NOTE=("wg /usr/bin/wg" "" "WireGuard in the kernel" "this host routes traffic for its peers"
		"needed only when peers reach the LAN or the internet through this host" "" "2 config(s)" "version 1.90.1"
		"Some peers are advertising routes but --accept-routes is false"
		"peers connect to this port: it must be open in the firewall (O opens it)"
		"peers connect to this port: it must be open in the firewall (O opens it)")
	Y_JT=("" "" "" firewall firewall "" "" "" "" firewall firewall)
	return 0
}

# What one more server adds: OpenVPN and strongSwan, and something in public.
fr_vpn_more() {
	T_BK+=(ov ip) T_NAME+=(office branch-to-the-main-office) T_IF+=(office branch-to-the-main-office) T_UP+=(1 1)
	T_ADDR+=(udp "'gw-a' @ 172.17.0.4[4500]") T_PORT+=(1194 "") T_PUB+=("" "") T_NPEER+=(1 1)
	T_RX+=(3134 84) T_TX+=(3132 84) T_HS+=(0 0) T_CONF+=(-1 -1) T_AUTO+=("" "")
	T_NOTE+=("/etc/openvpn/server/office.conf|/etc/openvpn/server/crl.pem|/etc/openvpn/easy-rsa|server" "IKEv2|'gw-b' @ 172.17.0.2[4500]")
	CRL_LEFT=3
	local n
	for n in "ov 4 alice 127.0.0.1:50134 10.44.0.6/32 3134 3132 1 1 1797498000 0 2029-04-06" \
		"ov 4 bob - - 0 0 0 0 - 1 2029-04-06" "ip 5 lan - 10.62.0.0/24 84 84 1 1 1797498000 0 -"; do
		# shellcheck disable=SC2086 # words on purpose
		set -- $n
		P_BK+=("$1") P_TUN+=("$2") P_NAME+=("$3") P_PUB+=("") P_EP+=("${4#-}") P_ALLOW+=("${5#-}") P_HS+=("") P_RX+=("$6") P_TX+=("$7")
		P_KA+=("") P_ON+=("$8") P_LIVE+=("$9") P_LAST+=("${10#-}") P_OFF+=("${11}") P_EXP+=("${12#-}")
		P_OS+=("") P_DNS+=("") P_EXIT+=(0) P_RELAY+=("") P_CUR+=("") P_CFG+=(-1) P_SINCE+=("") P_FIRST+=("") P_WEEK+=("") P_DAYS+=("") P_ROUTE+=("10.61.0.0/24")
	done
	TS_KEYX=2026-12-20T10:00:00Z TS_SSH=true TS_ADV="10.5.0.0/24 192.168.9.0/24" TS_APP=10.5.0.0/24
	W_HP=(build-box.tail1234.ts.net:443 :2222) W_PUB=(1 0) W_PATH=(/ tcp) W_TO=(http://127.0.0.1:3000 127.0.0.1:22)
}

frames_states() {
	printf '%s\n' offpeer expired funnel openvpn ovpnclient ipsec
	printf '%s\n' tunnels peers configs system search noresults help settings pending empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' tailnet exitnode stale neverpeer downpeer badmode longname ssh denied nothing end
}

frames_deep() {
	printf '%s\n' tunnels peers help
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
	fr_vpn_fixture

	case $st in
	offpeer) P_OFF[1]=1 P_LIVE[1]=0 N_OFF[1]=1 ;;
	expired) P_EXP[1]=2026-12-01 P_KA[1]=25 N_EP[1]=home.example.org:51820 EX_JOB=off ;;
	funnel | openvpn | ovpnclient | ipsec) fr_vpn_more ;;
	esac
	case $st in
	tunnels | longname | ssh | tailnet | funnel | openvpn | ipsec) SHEET=0 ;;
	offpeer | expired | ovpnclient | peers | exitnode | stale | neverpeer | downpeer | end) SHEET=1 ;;
	configs | badmode) SHEET=2 ;;
	system) SHEET=3 ;;
	search)
		SEARCHING=1
		QUERY="wg0"
		;;
	noresults)
		SEARCHING=1
		QUERY="zzzz-no-tunnel"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		LOADED=0
		fr_vpn_clear
		;;
	empty)
		fr_vpn_clear
		WG="" TS=""
		;;
	nothing)
		fr_vpn_clear
		SHEET=2
		CONF_ST=denied
		;;
	denied)
		SHEET=0
		VP_VIA=none
		WG_ST=denied
		WG_ERR="Unable to access interface wg0: Operation not permitted"
		;;
	toast)
		TOAST="✔ peer tablet added to wg0"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		BUSY_MSG="reading WireGuard and Tailscale…"
		JOB=scan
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
	esac
	[[ $st == ssh ]] && NT_SSH=1 NT_SSH_IN=1 NT_SSH_FROM=10.8.0.2 NT_SSH_LADDR=10.8.0.1 NT_SSH_PORT=22

	build_list
	case $st in
	longname) SEL=2 ;;
	tailnet | funnel) SEL=3 ;;
	openvpn) SEL=4 ;;
	ipsec) SEL=5 ;;
	offpeer | expired) SEL=1 ;;
	ovpnclient) SEL=7 ;;
	exitnode) SEL=5 ;;
	stale) SEL=1 ;;
	neverpeer) SEL=2 ;;
	downpeer) SEL=3 ;;
	badmode) SEL=1 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
