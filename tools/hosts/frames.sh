# frames.sh — the hosts tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the arrays
# are filled exactly as scan_file/scan_apply would fill them (E_* per name,
# R_* the scanner's rows, G_* groups, X_* problems, P_* profiles, B_FILE
# backups), and nothing here reads or writes a real hosts file, resolves a
# name or flushes a DNS cache. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="HOSTS MANAGER"
	TUI_DWG="HST-008"
	SUDO=""
	return 0
}

fr_hosts_reset() {
	E_LN=() E_IP=() E_NM=() E_ON=() E_G=() E_NN=() E_POS=() E_FL=() E_OT=() E_FIRST=() E_CM=()
	R_IDX=() R_NM=() R_ST=() R_DC=() R_AUX=() R_HAY=()
	G_NAME=() G_S=() G_E=() G_N=() G_ON=() G_CF=() G_DUP=() G_FOLD=() G_KIND=() G_SRC=()
	RL_G=() RL_S=() RL_T=() RL_ON=0
	HC_ALL=$'\n' HC_N=0 HC_BAD=0 HC_MORE=0
	X_LN=() X_KIND=() X_TXT=()
	M_IP=() M_NM=()
	P_NAME=() P_AT=() P_N=() P_WHEN=() P_NOTE=() P_CUR=()
	B_FILE=() FL_CMDS=()
	T_LINES=0 T_NE=0 T_ON=0 T_CM=0 T_BL=0 T_BAD=0 T_NG=0 T_CR=0 T_BOM=0
	HF=/etc/hosts HF_STATE=ok HF_BYTES=2048 HF_W=1 HF_ADMIN=0 HF_SYS=0
	FL_LABEL="systemd-resolved" FL_ROOT=1
	DEFS="127.0.0.1 localhost,::1 localhost"
	BACKUP_DIR=/home/dev/.hosts-backups
	PROFILE_DIR=/home/dev/.hosts-profiles
	NOW=1797163200
	RES_NAME="" RES_VAL="" RES_VIA=""
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	return 0
}

# ln ip name on group nn pos flag other first comment
fr_e_add() {
	local i=${#E_LN[@]}
	E_LN[i]=$1 E_IP[i]=$2 E_NM[i]=$3 E_ON[i]=$4 E_G[i]=$5 E_NN[i]=$6 E_POS[i]=$7
	E_FL[i]=$8 E_OT[$i]=$9 E_FIRST[i]=${10} E_CM[i]=${11}
}

fr_r_add() { # idx name status code aux hay
	local i=${#R_IDX[@]}
	R_IDX[i]=$1 R_NM[i]=$2 R_ST[i]=$3 R_DC[i]=$4 R_AUX[i]=$5 R_HAY[i]=$6
}

fr_g_add() { # name start end names on conflicts dups fold kind
	local i=${#G_NAME[@]}
	G_NAME[i]=$1 G_S[i]=$2 G_E[i]=$3 G_N[i]=$4 G_ON[i]=$5 G_CF[i]=$6 G_DUP[i]=$7
	G_FOLD[i]=$8 G_KIND[i]=$9 G_SRC[i]=${10:-}
}

fr_x_add() { # line kind text
	local i=${#X_LN[@]}
	X_LN[i]=$1 X_KIND[i]=$2 X_TXT[i]=$3
}

fr_p_add() { # name epoch names when note current
	local i=${#P_NAME[@]}
	P_NAME[i]=$1 P_AT[i]=$2 P_N[i]=$3 P_WHEN[i]=$4 P_NOTE[i]=$5 P_CUR[i]=$6
}

# One Linux /etc/hosts: the usual defaults, a commented api line, a
# multi-name db line, a disabled entry, an example.com conflict pair plus
# a duplicate, a bad name, a small mixed group and a folded pasted block
# list — and two problem lines.
fr_hosts_linux() {
	fr_hosts_reset
	local now=1797163200

	fr_e_add 1 127.0.0.1 localhost.localdomain 1 -1 2 1 "" "" 0 ""
	fr_e_add 1 127.0.0.1 localhost 1 -1 2 2 "" "" 0 ""
	fr_e_add 2 255.255.255.255 broadcasthost 1 -1 1 1 "" "" 0 ""
	fr_e_add 3 ::1 ip6-localhost 1 -1 2 1 "" "" 0 ""
	fr_e_add 3 ::1 ip6-loopback 1 -1 2 2 "" "" 0 ""
	fr_e_add 4 127.0.0.1 api.dev.local 1 -1 1 0 "" "" 0 "main api"
	fr_e_add 5 10.0.0.14 db.internal 1 -1 2 1 "" "" 0 ""
	fr_e_add 5 10.0.0.14 db 1 -1 2 2 "" "" 0 ""
	fr_e_add 6 10.0.0.15 old-db.internal 0 -1 1 1 "" "" 0 ""
	fr_e_add 7 192.168.1.50 nas.local 1 -1 1 1 "" "" 0 ""
	fr_e_add 8 203.0.113.9 example.com 1 -1 1 1 conflict "198.51.100.9" 8 ""
	fr_e_add 9 198.51.100.9 example.com 1 -1 1 1 conflict "203.0.113.9" 8 ""
	fr_e_add 10 203.0.113.9 example.com 1 -1 1 1 dup "" 8 ""
	fr_e_add 11 127.0.0.1 "_bad_name!" 1 -1 1 1 badname "" 0 ""
	fr_e_add 12 10.0.0.20 cache.local 1 0 1 1 "" "" 0 ""
	fr_e_add 13 10.0.0.21 queue.local 1 0 1 1 "" "" 0 ""
	fr_e_add 14 10.0.0.30 intranet.local 0 0 1 1 "" "" 0 ""

	fr_g_add dev-block 12 14 3 2 0 0 0 group
	fr_g_add "203.0.113.0 list" 16 18 400 380 2 1 1 run
	fr_g_add ads-blocklist 20 38 1200 1200 0 0 1 group \
		"0.0.0.0 https://raw.lists.example.org/some/quite/long/path/hosts-unified.txt"

	fr_x_add 40 unclosed "# >>> group broken-link"
	fr_x_add 44 bad "this line is not valid at all"

	fr_r_add 0 localhost.localdomain 127.0.0.1 g "" "localhost.localdomain 127.0.0.1"
	fr_r_add 1 localhost 127.0.0.1 g "" "localhost 127.0.0.1"
	fr_r_add 2 broadcasthost 255.255.255.255 g "" "broadcasthost 255.255.255.255"
	fr_r_add 3 ip6-localhost ::1 g "" "ip6-localhost ::1"
	fr_r_add 4 ip6-loopback ::1 g "" "ip6-loopback ::1"
	fr_r_add 5 api.dev.local 127.0.0.1 g "" "api.dev.local 127.0.0.1 main api"
	fr_r_add 6 db.internal 10.0.0.14 g "" "db.internal 10.0.0.14 db"
	fr_r_add 7 db 10.0.0.14 g "" "db 10.0.0.14 db.internal"
	fr_r_add 8 old-db.internal 10.0.0.15 d "" "old-db.internal 10.0.0.15"
	fr_r_add 9 nas.local 192.168.1.50 g "" "nas.local 192.168.1.50"
	fr_r_add 10 example.com 203.0.113.9 r "" "example.com 203.0.113.9 conflict"
	fr_r_add 11 example.com 198.51.100.9 r "" "example.com 198.51.100.9 conflict"
	fr_r_add 12 example.com 203.0.113.9 y "" "example.com 203.0.113.9 duplicate"
	fr_r_add 13 "_bad_name!" 127.0.0.1 y "" "_bad_name! 127.0.0.1"
	fr_r_add 14 cache.local 10.0.0.20 g dev-block "cache.local 10.0.0.20 dev-block"
	fr_r_add 15 queue.local 10.0.0.21 g dev-block "queue.local 10.0.0.21 dev-block"
	fr_r_add 16 intranet.local 10.0.0.30 d dev-block "intranet.local 10.0.0.30 dev-block"
	fr_r_add 18 "[+] 203.0.113.0 list" "400 names" y run "203.0.113.0 list folded"
	fr_r_add 19 "[+] ads-blocklist" "1.2k names" g group "ads-blocklist folded"
	fr_r_add 20 "# >>> group broken-link" unclosed r line "line 40 broken-link unclosed"
	fr_r_add 21 "this line is not valid at all" bad r line "line 44 not valid bad"

	M_IP=(::1)
	M_NM=(localhost)

	fr_p_add dev $((now - 7200)) 14 "2026-12-13 10:00" "laptop dev" 1
	fr_p_add travel $((now - 259200)) 3 "2026-12-10 12:00" "hotel wifi" 0
	fr_p_add old-office $((now - 2592000)) 22 "2026-11-13 09:30" "" 0

	B_FILE=("$BACKUP_DIR/hosts-20261213-115801" "$BACKUP_DIR/hosts-20261212-093015"
		"$BACKUP_DIR/hosts-20261201-080000")
	FL_CMDS=("resolvectl flush-caches")

	T_LINES=48 T_NE=17 T_ON=15 T_CM=6 T_BL=5 T_BAD=2 T_NG=3 T_CR=0 T_BOM=0
	hs_rank_groups
	return 0
}

frames_states() {
	printf '%s\n' entries groups profiles system search noresults help \
		settings pending empty toast busy compact smallfull tiny \
		checked refresh
	((FR_QUICK)) && return 0
	printf '%s\n' enmulti encomment enoff enconf enconf2 endup enbad \
		engroup enfold enprob enunclosed profold sysdns sysdefs sysbackup \
		resolved resmiss nofile end chkdiff chkgone chkfold refbad refnew
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. entries carries both layouts (auto
	# switches at 64x16), the help overlay has to fit at every size.
	printf '%s\n' entries help
}

fr_hosts_pick() { # f_idx value : select the row holding it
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
	fr_hosts_linux

	case $st in
	entries | enmulti | encomment | enoff | enconf | enconf2 | endup | enbad | \
		engroup | enfold | enprob | enunclosed | resolved | resmiss) SHEET=0 ;;
	checked | chkdiff | chkgone | chkfold)
		hc_apply <<<$'U|10.0.0.14|ping\nU|192.168.1.50|\nU|10.0.0.20|\nU|10.0.0.21|TCP 22 refused
Q|db.internal|10.0.0.14|ok|10.0.0.14\nQ|nas.local|192.168.1.50|own|\nQ|queue.local|10.0.0.21|none|
Q|cache.local|10.0.0.20|differs|203.0.113.20,203.0.113.21\nQ|api.dev.local|127.0.0.1|differs|198.51.100.7'
		;;
	groups) SHEET=1 ;;
	refresh | refbad | refnew)
		SHEET=1 RL_ON=1
		[[ $st == refresh ]] && RL_G=(ads-blocklist) RL_S=(ok) RL_T=("3h ago: 1200 names, +14 -2")
		[[ $st == refbad ]] && RL_G=(ads-blocklist) RL_S=(size) RL_T=("2d ago: not applied: from 1200 to 12 names at once")
		;;
	profiles | profold) SHEET=2 ;;
	system | sysdns | sysdefs | sysbackup) SHEET=3 ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="db"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-host"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_hosts_reset
		HF_STATE=pending
		LOADED=0
		;;
	empty)
		E_LN=() E_IP=() E_NM=() E_ON=() E_G=() E_NN=() E_POS=() E_FL=() E_OT=() E_FIRST=() E_CM=()
		R_IDX=() R_NM=() R_ST=() R_DC=() R_AUX=() R_HAY=()
		G_NAME=() G_S=() G_E=() G_N=() G_ON=() G_CF=() G_DUP=() G_FOLD=() G_KIND=()
		X_LN=() X_KIND=() X_TXT=()
		T_LINES=3 T_NE=0 T_ON=0 T_CM=1 T_BL=1 T_BAD=0 T_NG=0
		;;
	nofile) HF_STATE=missing ;;
	toast)
		TOAST="✔ api.dev.local is now off"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="reading the hosts file…"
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
	resolved)
		RES_NAME=db.internal
		RES_VAL="10.0.0.14"
		RES_VIA="hosts file"
		;;
	resmiss)
		RES_NAME=old-db.internal
		RES_VAL=""
		RES_VIA="hosts file"
		;;
	end) SHEET=0 ;;
	esac

	build_list

	case $st in
	enmulti) fr_hosts_pick 0 ;;
	encomment) fr_hosts_pick 5 ;;
	enoff) fr_hosts_pick 8 ;;
	enconf) fr_hosts_pick 10 ;;
	enconf2) fr_hosts_pick 11 ;;
	endup) fr_hosts_pick 12 ;;
	enbad) fr_hosts_pick 13 ;;
	engroup) fr_hosts_pick 14 ;;
	enfold) fr_hosts_pick 18 ;;
	enprob) fr_hosts_pick 20 ;;
	enunclosed) fr_hosts_pick 21 ;;
	profold) fr_hosts_pick 2 ;;
	sysdns) fr_hosts_pick 1 ;;
	sysdefs) fr_hosts_pick 2 ;;
	sysbackup) fr_hosts_pick 3 ;;
	resolved) fr_hosts_pick 6 ;;
	resmiss) fr_hosts_pick 8 ;;
	checked) fr_hosts_pick 14 ;;
	chkdiff) fr_hosts_pick 5 ;;
	chkgone) fr_hosts_pick 9 ;;
	chkfold) fr_hosts_pick 19 ;;
	refresh | refbad | refnew) fr_hosts_pick 2 ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
