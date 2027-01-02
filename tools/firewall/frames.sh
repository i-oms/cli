# frames.sh — the firewall tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: three hosts
# fed through scan_apply exactly as scan_job output would be (ufw with
# rules, listeners and presets; a netsh and a macOS mini-set for their
# detail branches), then rebuild() derives the status rows, the exposure
# verdicts (the real fw_eval) and preset states. Nothing here runs ufw,
# netsh, socketfilterfw or writes a file.
# See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="FIREWALL MANAGER"
	TUI_DWG="FWL-011"
	SUDO=""
	return 0
}

fr_fw_reset() {
	for v in $VARS; do unset "$v"; done
	VARS=""
	T_KEY=() T_LBL=() T_VAL=() T_CODE=() T_HINT=()
	U_ID=() U_ACT=() U_DIR=() U_PROTO=() U_PORTS=() U_SRC=() U_IF=() U_CMT=()
	U_EN=() U_V6=() U_GRP=() U_CATCH=() U_MAIN=() U_RAW=() U_PROF=() U_PROG=() U_SVC=() U_UNK=() U_JMP=() U_CNT=() U_SHD=() U_PAR=() U_TILL=()
	D_FAM=() D_PROTO=() D_IP=() D_PORT=() D_CIP=() D_CPORT=() D_NAME=() D_VERD=() D_SRC=()
	DK_ST="" DK_VER="" DK_IPT="" DK_IPT6="" DK_DRV="" DK_NOTE="" DK_STRICT=0 IP6_ON=0 DK_IFS="" CNT_UP="" GAP6=0 MV_GRP=""
	SE_KEY=() SE_NAME=() SE_FAM=() SE_KIND=() SE_N=() SE_FLAG=() SE_REF=() SE_IN=() SE_CMT=()
	NA_ID=() NA_KIND=() NA_FAM=() NA_PROTO=() NA_PORTS=() NA_TO=() NA_IF=() NA_OWN=() NA_CMT=() NA_RAW=()
	IPF4="" IPF6="" POL_FWD="" POL_FWD6=""
	H_KEY=() H_HOOK=() H_POL=()
	X_PROTO=() X_PORT=() X_ADDRS=() X_NAME=() X_PID=() X_SC=() X_LC=() X_SVCS=()
	E_PORT=() E_PROTO=() E_NAME=() E_VERD=() E_CODE=() E_RULE=() E_LI=() E_WHY=() E_DK=()
	S_KEY=() S_LBL=() S_VAL=() S_CODE=() S_HINT=() S_WORD=()
	PR_NAME=() PR_DESC=() PR_RULES=() PR_OWN=() PR_HAVE=() PR_TOT=()
	K_FILE=()
	BK=pending AVAIL="" ROOTOK=0 BINS=""
	ADMIN=0
	FW_ON="" POL_IN="" POL_OUT="" LOGV="" BK_NOTE="" NEED_ROOT=0
	ZONE="" NFT_T="" NFT_TO="" PROFILE="" PROF_OFF=0
	SSHD_PORTS=22
	POL_IN6="" POL_OUT6="" SES_ZONE="" RT_IDX=" " Z_KEY=() Z_POL=()
	NT_SSH=0 NT_SSH_IN=0 NT_SSH_LADDR="" NT_SSH_FROM="" NT_SSH_PORT=""
	SHOW_ALL=0
	ROLLBACK=60
	PRESETS_FILE=/nonexistent-fw-presets.conf
	BACKUP_DIR=/home/dev/.fw-backups
	STATE_DIR=/home/dev/.fw-state
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	return 0
}

# A ufw host: ssh allowed and rate-limited (the limit is shadowed), web
# open, postgres denied, grafana from the LAN only, wireguard open with
# nothing listening, a disabled 8080 rule and the catch-all policy row.
# Listeners: postgres (blocked), nginx (open), grafana, redis and ollama
# (loopback), sshd (open).
fr_fw_ufw() {
	fr_fw_reset
	scan_apply <<'EOF'
B|ufw|ufw nft iptables|1|/usr/sbin/ufw
S|on|deny|allow|low
T|version|ufw version|0.36.2|d|
T|rules|User rules|10|g|Enter views them (2)
P|22
U|allow 22/tcp|allow|in|tcp|22|any||OpenSSH|1|0||0|1||allow 22/tcp comment OpenSSH||
U|limit 22/tcp|limit|in|tcp|22|any|||1|0||0|1||limit 22/tcp||
U|allow 80,443/tcp|allow|in|tcp|80,443|any||web|1|0||0|1||allow 80,443/tcp comment web||
U|deny 5432/tcp|deny|in|tcp|5432|any||postgres blocked|1|0||0|1||deny 5432/tcp comment postgres blocked||
U|allow from 192.168.0.0/16 to any port 3000 proto tcp|allow|in|tcp|3000|192.168.0.0/16||grafana lan|1|0||0|1||allow from 192.168.0.0/16 to any port 3000 proto tcp comment grafana lan||
U|allow 51820/udp|allow|in|udp|51820|any||wireguard|1|0||0|1||allow 51820/udp comment wireguard||
U|allow 8080/tcp|allow|in|tcp|8080|any||old api|0|0||0|1||allow 8080/tcp comment old api||
U|allow out 443/tcp|allow|out|tcp|443|any|||1|0||0|1||allow out 443/tcp||
U|(default deny incoming)|deny|in|any||any|||1|0||1|1||(default deny incoming)||
U|allow 53/udp|allow|in|udp|53|any||dns udp|1|0||0|1||allow 53/udp comment dns udp||
L|tcp|4|0.0.0.0|5432|2345|postgres|postgresql
L|tcp|4|0.0.0.0|80|1234|nginx|www-data
L|tcp|4|0.0.0.0|443|1234|nginx|www-data
L|tcp|4|192.168.1.20|3000|3456|grafana|grafana
L|tcp|4|127.0.0.1|6379|4567|redis-server|redis
L|tcp|4|0.0.0.0|22|900|sshd|root
L|tcp|4|127.0.0.1|11434|7890|ollama|dev
EOF
	load_presets
	rebuild
	return 0
}

# Windows (netsh): one program rule for nginx.exe, the profile is Domain.
fr_fw_win() {
	fr_fw_reset
	scan_apply <<'EOF'
B|netsh|netsh|1|C:\Windows\System32\netsh.exe
S|on|deny|allow|low|Domain
U|Nginx HTTP|Allow|in|TCP|80|any|||1|0||0|1|Domain,Private|Nginx HTTP|C:\Program Files\nginx\nginx.exe|
U|Block SMB|Block|in|TCP|445|any|||1|0||0|1|Domain|Block SMB|Any|
L|tcp|4|0.0.0.0|80|1234|nginx.exe|www-data
EOF
	load_presets
	rebuild
	return 0
}

# nftables: two base chains, rules with counters (the hit bars), an accept with a
# condition nobody can judge (so 9100 is "unknown"), a catch-all drop at the end.
fr_fw_nft() {
	fr_fw_reset
	scan_apply <<'EOF'
B|nft|nft iptables|1|/usr/sbin/nft
S|on|deny||log rules|inet filter input
H|inet filter input|input|drop
H|inet filter output|output|accept
U|inet filter input 4|allow|in|any||any|ct|connection state|1|0|inet filter input|0|1||ct state established,related counter packets 981234 bytes 812345678 accept||
U|inet filter input 5|allow|in|tcp|22|any|||1|0|inet filter input|0|1||tcp dport 22 counter packets 4120 bytes 301233 accept||
U|inet filter input 6|allow|in|tcp|80-443|any|||1|0|inet filter input|0|1||tcp dport { 80, 443 } counter packets 51234 bytes 9912345 accept||
U|inet filter input 7|deny|in|tcp|5432|any|||1|0|inet filter input|0|1||tcp dport 5432 counter packets 37 bytes 2220 drop||
U|inet filter input 10|allow|in|any||any|||1|0|inet filter input|0|1||meta mark 0x00000001 accept|||1
U|inet filter input 8|deny|in|any||any|||1|0|inet filter input|1|1||counter packets 1290 bytes 88000 drop||
U|inet filter output 9|allow|out|tcp|443|any|||1|0|inet filter output|0|0||tcp dport 443 accept||
L|tcp|4|0.0.0.0|22|900|sshd|root
L|tcp|4|0.0.0.0|80|1234|nginx|www-data
L|tcp|4|0.0.0.0|9100|1300|node_exporter|prom
EOF
	load_presets
	rebuild
	return 0
}

# nftables with a timed rule, a rate limit, rules on address sets and forwards, one of
# them to another machine while IP forwarding is off.
fr_fw_sets() {
	fr_fw_reset
	NT_SSH=1 NT_SSH_IN=1 NT_SSH_FROM=203.0.113.9 NT_SSH_PORT=22
	scan_apply <<'EOF'
B|nft|nft|1|/usr/sbin/nft
S|on|deny|deny|log rules|inet filter input
H|inet filter input|input|drop
H|inet filter output|output|drop
W|0|1
U|inet filter input 4|deny|in|any||@a-blocklist-with-25-chars||the list from the office firewall|1|0|inet filter input|0|1||ip saddr @a-blocklist-with-25-chars drop||4
U|inet filter input 5|deny|in|tcp|22|any||at most 10 a minute per address|1|0|inet filter input|0|1||tcp dport 22 ct state new add @cli_rate4_tcp_22 { ip saddr limit rate over 10/minute burst 10 packets } drop||3
U|inet filter input 6|allow|in|tcp|22|any|||1|0|inet filter input|0|1||tcp dport 22 accept||
U|inet filter input 7|allow|in|tcp|8080|any||demo|1|0|inet filter input|0|1||tcp dport 8080 meta time < 1893456000 accept||1|||||on 2030-01-01 00:00
U|inet filter input 8|allow|in|tcp|9000|any|||1|0|inet filter input|0|1||tcp dport 9000 meta time < 1700000000 accept||1|||||over 2023-11-14 22:13
U|inet filter input 9|allow|in|tcp|5432|@office|||1|0|inet filter input|0|1||ip saddr @office tcp dport 5432 accept||4
Y|inet filter a-blocklist-with-25-chars|a-blocklist-with-25-chars|4|ipv4_addr|48211|net,timeout|1|0|
Y|inet filter office|office|4|ipv4_addr|0|net,timeout|1|0|the office
Y|inet filter old|old|6|ipv6_addr|12|net,timeout|0|0|
Y|inet filter mine|mine|4|ipv4_addr|3|net|0|1|
F|inet cli_nat prerouting 4|forward|4|tcp|8080|10.0.0.5:80||1|fwd-tcp-8080|meta nfproto ipv4 tcp dport 8080 dnat ip to 10.0.0.5:80
F|inet cli_nat postrouting 5|masquerade|4|tcp|80||10.0.0.5|1|fwd-tcp-8080|ip daddr 10.0.0.5 tcp dport 80 ct status dnat masquerade
F|inet cli_nat prerouting 6|forward||udp|5353|:53||1|fwd-udp-5353|udp dport 5353 redirect to :53
F|ip nat DOCKER 7|forward|4|tcp|49153|172.17.0.2:80||0||tcp dport 49153 dnat to 172.17.0.2:80
L|tcp|4|0.0.0.0|22|900|sshd|root
EOF
	load_presets
	rebuild
	return 0
}

# macOS application firewall: only the status sheet has rows.
fr_fw_mac() {
	fr_fw_reset
	scan_apply <<'EOF'
B|macos|macos|0|/usr/libexec/socketfilterfw
S|on|allow||low
T|globalstate|Application firewall|enabled|g|t turns it on or off
T|stealth|Stealth mode|disabled|d|drops probes that the firewall does not answer
T|blockall|Block all incoming|disabled|y|blocks everything not explicitly allowed
EOF
	load_presets
	rebuild
	return 0
}

# iptables with Docker, IPv4 and IPv6 apart: a published port past the rules (8080), one
# that DOCKER-USER stops (9000-9002) or limits to a source (8090), one on loopback, a
# deny behind the allow that covers it, a deny without its IPv6 twin, counters.
fr_fw_docker() {
	fr_fw_reset
	scan_apply <<'EOF'
B|iptables|ufw nft iptables|1|/usr/sbin/iptables
I|1|eth0|378592
S|always||||
Q|INPUT|deny
Q|OUTPUT|allow
U|4 INPUT 1|allow|in|any||any|lo||1|0|INPUT|0|1||-A INPUT -i lo -j ACCEPT|||0||981
U|4 INPUT 2|allow|in|tcp|22|any|||1|0|INPUT|0|1||-A INPUT -p tcp -m tcp --dport 22 -j ACCEPT|||0||4120
U|4 INPUT 3|deny|in|tcp|22|10.1.0.0/16|||1|0|INPUT|0|1||-A INPUT -s 10.1.0.0/16 -p tcp -m tcp --dport 22 -j DROP|||0||0
U|4 INPUT 4|deny|in|tcp|8888|any|||1|0|INPUT|0|1||-A INPUT -p tcp -m tcp --dport 8888 -j DROP|||0||0
U|4 DOCKER-USER 1|deny|docker|tcp|9000-9002|any|||1|0|DOCKER-USER|0|0||-A DOCKER-USER -p tcp -m conntrack --ctstate DNAT --ctorigdstport 9000:9002 --ctdir ORIGINAL -j DROP|||0||3
U|4 DOCKER-USER 2|deny|docker|tcp|8090|!192.168.1.20/32||office only|1|0|DOCKER-USER|0|0||-A DOCKER-USER ! -s 192.168.1.20/32 -p tcp -m conntrack --ctstate DNAT --ctorigdstport 8090 --ctdir ORIGINAL -j DROP|||1||0
U|4 DOCKER-USER 3|allow|docker|any||any|||1|0|DOCKER-USER|1|0||-A DOCKER-USER -j RETURN|||0||240
Q|INPUT6|allow
Q|OUTPUT6|allow
T|persist|Saved for boot|not saved|d|Enter saves the live rules for the next boot
O|on0|29.10.2|/usr/sbin/iptables|/usr/sbin/ip6tables|iptables|
D|4|tcp||8080|172.18.0.2|80|web|open|
D|6|tcp||8080|fd03:9b9c:847c::2|80|web|open|
D|4|tcp||8090|172.19.0.2|80|a-container-with-a-rather-long-name-1|closed|192.168.1.20/32
D|4|udp|127.0.0.1|53|172.18.0.3|53|resolver|local|
D|4|tcp||9000|172.18.0.3|9000|minio|closed|
P|22
L|tcp|4|0.0.0.0|22|900|sshd|root
L|tcp|4|0.0.0.0|8080|330|docker-proxy|root
L|tcp|6|::|8080|336|docker-proxy|root
L|udp|4|127.0.0.1|53|585|docker-proxy|root
EOF
	load_presets
	rebuild
	return 0
}

frames_states() {
	printf '%s\n' status rules exposure presets search noresults help settings \
		pending empty toast busy compact smallfull tiny
	((FR_QUICK)) && return 0
	printf '%s\n' rulelimit ruledb rulecatch ruledis expopub expoidle \
		presetweb presetpart presetno sshrisk winfw macfw nftstatus nftrule \
		dkstatus dkrule dkshadow dkgap dkbypass dkclosed \
		sets setempty setmine setnone forwards fwddead fwdother ruletimed ruleover rulerate ruleset end
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. status carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' status help
}

fr_fw_pick() { # f_idx value : select the row holding it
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
	fr_fw_ufw

	case $st in
	status | sshrisk) SHEET=0 ;;
	rules | rulelimit | ruledb | rulecatch | ruledis) SHEET=1 ;;
	exposure | expopub | expoidle) SHEET=2 ;;
	presets | presetweb | presetpart | presetno) SHEET=3 ;;
	search)
		SHEET=1
		SEARCHING=1
		QUERY="ssh"
		;;
	noresults)
		SHEET=1
		SEARCHING=1
		QUERY="zzzz-no-rule"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_fw_reset
		BK=pending
		LOADED=0
		;;
	empty)
		SHEET=1
		U_ID=() U_ACT=() U_DIR=() U_PROTO=() U_PORTS=() U_SRC=() U_IF=() U_CMT=()
		U_EN=() U_V6=() U_GRP=() U_CATCH=() U_MAIN=() U_RAW=() U_PROF=() U_PROG=() U_SVC=() U_UNK=() U_JMP=() U_CNT=() U_SHD=() U_PAR=() U_TILL=()
		build_presets
		;;
	toast)
		TOAST="✔ added: allow 8080/tcp"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="reading the firewall…"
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
	sshrisk)
		NT_SSH=1 NT_SSH_IN=1
		NT_SSH_FROM=203.0.113.9
		NT_SSH_PORT=2222
		build_status
		;;
	winfw)
		SHEET=1
		fr_fw_win
		;;
	macfw)
		SHEET=0
		fr_fw_mac
		;;
	nftstatus)
		SHEET=0
		fr_fw_nft
		;;
	nftrule)
		SHEET=1
		fr_fw_nft
		;;
	dkstatus)
		SHEET=0
		fr_fw_docker
		;;
	dkrule | dkshadow | dkgap)
		SHEET=1
		fr_fw_docker
		;;
	dkbypass | dkclosed)
		SHEET=2
		fr_fw_docker
		;;
	ruletimed | ruleover | rulerate | ruleset)
		SHEET=1
		fr_fw_sets
		;;
	sets | setempty | setmine)
		SHEET=4
		fr_fw_sets
		;;
	setnone) SHEET=4 ;;
	forwards | fwddead | fwdother)
		SHEET=5
		fr_fw_sets
		;;
	end) SHEET=3 ;;
	esac

	build_list

	case $st in
	rulelimit) fr_fw_pick 1 ;;
	ruledb) fr_fw_pick 3 ;;
	rulecatch) fr_fw_pick 8 ;;
	ruledis) fr_fw_pick 6 ;;
	expopub) fr_fw_pick 1 ;;
	expoidle) fr_fw_pick 7 ;;
	presetweb) fr_fw_pick 0 ;;
	presetpart) fr_fw_pick 3 ;;
	presetno) fr_fw_pick 2 ;;
	sshrisk) fr_fw_pick 6 ;;
	winfw) fr_fw_pick 0 ;;
	nftrule) fr_fw_pick 2 ;;
	dkshadow) fr_fw_pick 2 ;;
	dkgap) fr_fw_pick 3 ;;
	dkrule) fr_fw_pick 5 ;;
	dkbypass) fr_fw_pick 1 ;;
	dkclosed) fr_fw_pick 3 ;;
	sets | forwards) fr_fw_pick 0 ;;
	setempty) fr_fw_pick 1 ;;
	setmine) fr_fw_pick 3 ;;
	fwddead) fr_fw_pick 2 ;;
	fwdother) fr_fw_pick 5 ;;
	ruletimed) fr_fw_pick 3 ;;
	ruleover) fr_fw_pick 4 ;;
	rulerate) fr_fw_pick 1 ;;
	ruleset) fr_fw_pick 0 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
