# frames.sh — the proc tool's frame states for check-frames.sh.
#
# Sourced by ../../check-frames.sh after run.sh. Fixtures only: the X_*
# process table, the A_* apps, the sort orders and the SY_* system row are
# set exactly as scan_apply would leave them (indices in pid order,
# _PX_/_PC_ lookup variables, ORD_* strings, sparkline histories), then
# pr_tree() builds the tree for real. Nothing here runs ps, /proc reads or
# signals a process. See CONTRIBUTING.md "Frame check".

frames_seed() {
	[[ -n ${_FR_SEEDED:-} ]] && return 0
	_FR_SEEDED=1
	TUI_TITLE="PROCESS MANAGER"
	TUI_DWG="PRC-012"
	SUDO=""
	return 0
}

fr_proc_reset() {
	[[ -n $VARS ]] && unset $VARS
	[[ -n $XVARS ]] && unset $XVARS
	[[ -n $HVARS ]] && unset $HVARS
	[[ -n $XTVARS ]] && unset $XTVARS
	[[ -n $OVARS ]] && unset $OVARS
	VARS="" XVARS="" HVARS="" XTVARS="" OVARS=""
	G_PATH=() G_MEM=() G_MAX=() G_PEAK=() G_OOM=() G_CPU=() G_QUO=() G_PIDS=()
	G_LOADED=0 G_ROOT="" G_VER=""
	O_T=() O_PID=() O_NM=() O_KB=() O_CG=() O_SC=() O_LIM=() O_SRC="" O_ROOT=0
	CO_T=() CO_SZ=() CO_MODE=() CO_UID=() CO_PID=() CO_NM=() CO_F=() CO_WHERE="" CO_NOTE=""
	RU_KIND=() RU_NAME=() RU_LIM=() RU_MIN=() RU_V=() RU_ST=() RU_SINCE=() RU_LAST=()
	RU_HEAD="" RU_BAD=0 RU_SCHED="" RU_EVERY="" RU_CH=""
	PSI_cpu="" PSI_memory="" PSI_io="" SY_NOW=0
	X_PID=() X_PPID=() X_USER=() X_CPU=() X_MEM=() X_RSS=() X_ET=() X_ST=()
	X_NICE=() X_THR=() X_K=() X_ACC=() X_COMM=() X_ARGS=()
	A_NAME=() A_N=() A_CPU=() A_RSS=() A_MEM=() A_PIDS=() A_K=()
	ORD_c="" ORD_m="" ORD_p="" ORD_n="" ORD_t=""
	ORD_i="" ORD_w="" ORD_f=""
	ORD_ac="" ORD_am="" ORD_an="" ORD_ak=""
	T_ORD=() T_PFX=() T_NF=()
	SY_NCPU=0 SY_LOAD="" SY_MT=0 SY_MA=0 SY_ST=0 SY_SF=0 SY_UP=0 SY_CPU=0
	SY_NP=0 SY_NR=0 SY_NZ=0 SY_NS=0 SY_NT=0 SY_NU=0
	BK=linux BK_NOTE=""
	SHOW_K=0 MINE=0 ME=dev
	FOLLOW="" FSET=" " COLL=""
	SORT_T=c SORT_A=c
	AUTO=5
	LOADED=1
	JOB=""
	BUSY_MSG=""
	SCAN_DONE_MSG=""
	return 0
}

# pid ppid user cpu mem rss et st nice thr kern acct comm args
fr_x_add() {
	local i=${#X_PID[@]}
	X_PID[i]=$1 X_PPID[i]=$2 X_USER[i]=$3 X_CPU[i]=$4 X_MEM[i]=$5 X_RSS[i]=$6
	X_ET[i]=$7 X_ST[i]=$8 X_NICE[i]=$9 X_THR[i]=${10} X_K[i]=${11} X_ACC[i]=${12}
	X_COMM[i]=${13} X_ARGS[i]=${14}
	printf -v "_PX_$1" '%s' "$i"
	VARS+=" _PX_$1"
}

fr_a_add() { # name n cpu rss mem pids kern
	local i=${#A_NAME[@]}
	A_NAME[i]=$1 A_N[i]=$2 A_CPU[i]=$3 A_RSS[i]=$4 A_MEM[i]=$5 A_PIDS[i]=$6 A_K[i]=$7
}

# One Linux host: init and its children (a hogging node with a worker, a
# postgres pair, a kernel thread, a zombie, a stopped worker, dockerd with
# a container, a long-named server with a python child, sshd + session).
fr_proc_linux() {
	fr_proc_reset

	fr_x_add 1 0 root 2 3 12288 2592000 S -5 42 0 360000 systemd "/sbin/init splash"
	fr_x_add 442 1 root 5 8 32768 2591900 S 0 1 0 720000 systemd-journald "/usr/lib/systemd/systemd-journald"
	fr_x_add 812 1 dev 953 182 1503232 86400 R 5 12 0 43920000 node "node /srv/api/server.js --port 8080"
	fr_x_add 813 812 dev 121 44 262144 80000 S 5 4 0 1200000 node "node /srv/api/worker.js"
	fr_x_add 1204 1 postgres 210 310 2097152 2500000 S 0 8 0 9000000 postgres "postgres: writer process"
	fr_x_add 1205 1204 postgres 88 95 786432 2500000 S 0 9 0 6000000 postgres "postgres: checkpointer process"
	fr_x_add 2100 1 root 0 0 0 2592000 I 0 1 1 0 kswapd0 "[kswapd0]"
	fr_x_add 3100 1 dev 0 0 0 3600 Z 0 1 0 0 zombie-app "[zombie-app] <defunct>"
	fr_x_add 4150 1 dev 0 12 65536 7200 T 10 3 0 50 paused-worker "/usr/local/bin/paused-worker --hold"
	fr_x_add 5200 1 root 134 260 3145728 2590000 S 0 38 0 18000000 dockerd "/usr/bin/dockerd -H fd:// --containerd=/run/containerd/containerd.sock"
	fr_x_add 6200 5200 root 45 120 1048576 2590000 S 0 20 0 5400000 containerd "/usr/bin/containerd"
	fr_x_add 7300 1 dev 30 20 131072 600 S 0 2 0 300 very-long-process-name-that-must-clip-in-the-row-now "/opt/long/very-long-process-name-that-must-clip-in-the-row-now --serve"
	fr_x_add 8300 7300 dev 67 88 524288 590 S 0 5 0 2000 python3 "python3 -m http.server 8000"
	fr_x_add 9001 1 root 3 5 8192 2592000 S 0 1 0 180000 sshd "/usr/sbin/sshd -D [listener]"
	fr_x_add 9002 9001 dev 1 3 4096 300 S 0 1 0 100 sshd "sshd: dev@pts/0"

	_PX_1=0 _PC_1="1 2 4 6 7 8 9 11 13" _PC_812=3 _PC_1204=5 _PC_5200=10 _PC_7300=12 _PC_9001=14
	VARS+=" _PC_1 _PC_812 _PC_1204 _PC_5200 _PC_7300 _PC_9001"
	_PQ_812="8080/tcp"
	_PU_5200="docker.service|9b2e44c1d2e3"
	_PD_9b2e44c1d2e3="shop-web"
	XVARS=" _PQ_812 _PU_5200 _PD_9b2e44c1d2e3"

	ORD_p="0 1 2 3 4 5 6 7 8 9 10 11 12 13 14"
	ORD_c="2 4 9 3 5 12 10 11 1 13 0 14 6 7 8"
	ORD_m="4 9 2 10 5 12 3 11 8 1 13 0 14 6 7"
	ORD_n="10 9 6 2 3 8 4 5 12 13 14 0 1 11 7"
	ORD_t="2 9 4 5 10 3 1 0 13 12 11 8 14 6 7"

	fr_a_add node 2 1074 1769472 226 "812 813" 0
	fr_a_add postgres 2 298 2883584 405 "1204 1205" 0
	fr_a_add systemd 1 2 12288 3 "1" 0
	fr_a_add sshd 2 4 12288 8 "9001 9002" 0
	fr_a_add dockerd 1 134 3145728 260 "5200" 0
	fr_a_add containerd 1 45 1048576 120 "6200" 0
	ORD_ac="0 1 4 5 3 2"
	ORD_am="1 4 0 5 3 2"
	ORD_an="5 4 0 1 3 2"
	ORD_ak="0 1 3 2 4 5"

	SY_NCPU=8 SY_LOAD="3.42 2.87 2.10" SY_MT=16777216 SY_MA=6291456
	SY_ST=4194304 SY_SF=1048576 SY_UP=2635200 SY_CPU=342
	SY_NP=15 SY_NR=3 SY_NZ=1 SY_NS=1 SY_NT=210 SY_NU=3

	_H_812="12 30 45 60 78 95" _HN_812=6
	_H_1204="15 18 21 20 21" _HN_1204=5
	_H_5200="10 12 13 13 13" _HN_5200=5
	_H_a_node="20 45 70 95 107" _HN_a_node=5
	_H_a_postgres="20 26 30 29 30" _HN_a_postgres=5
	H_SCPU="25 28 31 34 34" _HN_SCPU=5
	H_SMEM="60 61 62 62 63" _HN_SMEM=5
	HVARS=" _H_812 _HN_812 _H_1204 _HN_1204 _H_5200 _HN_5200 _H_a_node _HN_a_node _H_a_postgres _HN_a_postgres H_SCPU _HN_SCPU H_SMEM _HN_SMEM"

	# Files, i/o and swap; kills, dumps, groups and rules go through scan_apply's
	# own variables, as it leaves them.
	_XT_812="204800|912|1024|18432|2048|99999999999|88888888|0-3" _XF_812=89
	_XT_1204="0|84|65536|120|900|5000000|70000000|0-7"
	_XT_8300="1200|40||0|0|0|0|0-7"
	XTVARS=" _XT_812 _XF_812 _XT_1204 _XT_8300"
	ORD_i="2 4 12" ORD_w="2 12 4" ORD_f="2 4 12"
	SY_NOW=1798800000
	PSI_cpu="125|88|40||" PSI_memory="312|155|90|121|60" PSI_io="720|810|650|500|480"
	H_PCPU="2 4 9 12" H_PMEM="0 0 12 31" H_PIO="10 40 66 72"
	local c=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
	G_LOADED=1 G_VER=2 G_ROOT=/sys/fs/cgroup
	G_PATH=(/ /system.slice "/system.slice/docker-9b2e44c1d2e3${c:12}.scope" /user.slice/user-1000.slice/user@1000.service/app.slice/app-a-very-long-unit-name-indeed.scope)
	G_MEM=(8388608 4194304 1992294 65536) G_MAX=("" "" 2097152 "") G_PEAK=("" 5242880 2097152 "")
	G_OOM=(0 0 3 0) G_CPU=(1342 804 1530 "") G_QUO=("" "" 2000 "") G_PIDS=(210 120 38 4)
	O_SRC=journal
	O_T=(1798796000 1798100000) O_PID=(4711 312) O_NM=(node "a very long process name") O_KB=(1843200 524288)
	O_CG=("/system.slice/docker-9b2e44c1d2e3${c:12}.scope" /user.slice/user-1000.slice) O_SC=(group machine)
	O_LIM=(/system.slice "")
	_ON_node=2 OVARS=" _ON_node"
	CO_WHERE=systemd-coredump CO_NOTE="kept in /var/lib/systemd/coredump, old ones are removed by systemd"
	CO_T=(1798790000 1796000000) CO_SZ=(52428800 900) CO_MODE=(640 644) CO_UID=(0 1000) CO_PID=(812 "") CO_NM=(node core)
	CO_F=("/var/lib/systemd/coredump/core.node.1000.0123456789abcdef.812.1798790000000000.zst" "/srv/dumps/core")
	RU_KIND=(run cpu mem run) RU_NAME=(nginx node "~/srv/api/worker.js --with a long tail" backup-agent) RU_LIM=(1 80 2048 2) RU_MIN=(0 10 5 0)
	RU_V=(0 1074 262144 "") RU_ST=(bad wait ok "") RU_SINCE=(1798700000 1798799700 "" "") RU_LAST=(1798800000 1798800000 "" "")
	RU_SCHED=on RU_EVERY=5 RU_CH=phone

	pr_tree
	return 0
}

frames_states() {
	printf '%s\n' top tree apps system search noresults help settings \
		pending empty toast busy compact smallfull tiny missing \
		groups grpnone crashes dump rules
	((FR_QUICK)) && return 0
	printf '%s\n' hog kid zombie paused kernel dock mine follow sortmem \
		appnode appdock sysmem sysload sysproc fold end \
		grplimit grpother grpempty klog dumpopen dumpwhere nodumps psimem psiio \
		rulewait ruletext rulesched norules sortio
}

frames_deep() {
	# The full 40-200 x 8-50 geometry sweep covers these states; every other
	# state gets the boundary grid. top carries both layouts (auto switches
	# at 64x16), the help overlay has to fit at every size.
	printf '%s\n' top help
}

fr_proc_pick() { # f_idx value : select the row holding it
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
	fr_proc_linux

	case $st in
	top | hog | kid | zombie | paused | kernel | dock | mine | follow | sortmem) SHEET=0 ;;
	tree | fold) SHEET=1 ;;
	apps | appnode | appdock) SHEET=2 ;;
	system | sysmem | sysload | sysproc | psimem | psiio) SHEET=3 ;;
	groups | grplimit | grpother) SHEET=4 ;;
	grpnone) SHEET=4 G_LOADED=0 G_PATH=() ;;
	grpempty) SHEET=4 G_PATH=() BK=win ;;
	crashes | dump | dumpopen | dumpwhere) SHEET=5 ;;
	klog | nodumps) SHEET=5 O_SRC=denied O_T=() CO_T=() CO_F=() ;;
	rules | rulewait | ruletext | rulesched) SHEET=6 ;;
	norules) SHEET=6 RU_KIND=() RU_SCHED="" RU_BAD=2 ;;
	sortio) SORT_T=i ;;
	search)
		SHEET=0
		SEARCHING=1
		QUERY="node"
		;;
	noresults)
		SHEET=0
		SEARCHING=1
		QUERY="zzzz-no-proc"
		;;
	help) HELP=1 ;;
	settings)
		SETTINGS=1
		SET_ROW=1
		;;
	pending)
		fr_proc_reset
		BK=pending
		LOADED=0
		;;
	missing)
		fr_proc_reset
		BK=none
		BK_NOTE="no process table on this host"
		;;
	empty)
		X_PID=() X_PPID=() X_USER=() X_CPU=() X_MEM=() X_RSS=() X_ET=() X_ST=()
		X_NICE=() X_THR=() X_K=() X_ACC=() X_COMM=() X_ARGS=()
		A_NAME=() A_N=() A_CPU=() A_RSS=() A_MEM=() A_PIDS=() A_K=()
		ORD_c="" ORD_m="" ORD_p="" ORD_n="" ORD_t=""
		ORD_ac="" ORD_am="" ORD_an="" ORD_ak=""
		pr_tree
		;;
	toast)
		TOAST="✔ paused node (pid 812)"
		TOASTC=$GR
		;;
	busy)
		BG_PID=$$
		JOB=scan
		BUSY_MSG="reading processes…"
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
	kernel) SHOW_K=1 ;;
	mine) MINE=1 ;;
	follow)
		FOLLOW=812
		pr_follow_set
		;;
	sortmem) SORT_T=m ;;
	fold)
		COLL=" 1 "
		pr_tree
		;;
	end) SHEET=3 ;;
	esac

	build_list

	case $st in
	hog) fr_proc_pick 2 ;;
	kid) fr_proc_pick 3 ;;
	zombie) fr_proc_pick 7 ;;
	paused) fr_proc_pick 8 ;;
	kernel) fr_proc_pick 6 ;;
	dock) fr_proc_pick 9 ;;
	mine) fr_proc_pick 2 ;;
	sortmem) fr_proc_pick 4 ;;
	appnode) fr_proc_pick 0 ;;
	appdock) fr_proc_pick 4 ;;
	sysmem) fr_proc_pick 1 ;;
	sysload) fr_proc_pick 3 ;;
	sysproc) fr_proc_pick 5 ;;
	grplimit) fr_proc_pick 2 ;;
	grpother) fr_proc_pick 3 ;;
	klog) fr_proc_pick "$ROW_X" ;;
	crashes) fr_proc_pick 0 ;;
	dump) fr_proc_pick "$CO_AT" ;;
	dumpopen) fr_proc_pick $((CO_AT + 1)) ;;
	dumpwhere | nodumps) fr_proc_pick "$ROW_W" ;;
	psimem) fr_proc_pick 9 ;;
	psiio) fr_proc_pick 10 ;;
	rulewait) fr_proc_pick 1 ;;
	ruletext) fr_proc_pick 2 ;;
	rulesched | norules) fr_proc_pick "$ROW_X" ;;
	end) ((COUNT > 0)) && SEL=$((COUNT - 1)) ;;
	esac
	((COUNT > 0 && SEL >= COUNT)) && SEL=$((COUNT - 1))
	((SEL < 0)) && SEL=0
	return 0
}
